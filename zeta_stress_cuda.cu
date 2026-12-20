// /mnt/secure_work/zeta_stress/zeta_stress_cuda.cu
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <omp.h>
#include <fcntl.h>
#include <unistd.h>
#include <string.h>
#include <stdint.h>
#include <signal.h>
#include <pthread.h>
#include <cuda_runtime.h>

#define BLOCK_DEVICE "/dev/sdb"
#define POINTER_FILE "riemann_block_pointer.txt"
#define CSV_FILE     "riemann_chunks_summary.csv"

// 16.69 ТБ (запас ~109 ГБ от физического размера /dev/sdb = 16799395479552 байт)
const uint64_t MAX_DEVICE_LIMIT_BYTES = 16799350000000ULL;

// 6.4 млрд сэмплов на батч (в 10x больше v6.1 -> при STEP=2000000.0 шаг сетки идентичен)
const uint64_t TOTAL_SAMPLES = 6400000000ULL;
const size_t   MAX_ZEROS_PER_GPU = 50000000ULL; // Буфер на 50 млн нулей на GPU (~400 МБ VRAM)

static volatile sig_atomic_t g_stop_requested = 0;

void handle_sigint(int sig) {
    (void)sig;
    g_stop_requested = 1;
    printf("\n[СИГНАЛ] Получен запрос на остановку. Завершаем текущий блок и сбрасываем на диск...\n");
}

#define CUDA_CHECK(call) do { \
    cudaError_t err = call; \
    if (err != cudaSuccess) { \
        fprintf(stderr, "CUDA Error at %s:%d: %s\n", __FILE__, __LINE__, cudaGetErrorString(err)); \
        exit(1); \
    } \
} while (0)

__device__ __forceinline__ double fast_zeta_wave_gpu(double t) {
    double omega = 0.5 * log(t * 0.15915494309189535);
    double phase1 = t * omega;
    double phase2 = t * (omega * 1.314159);

    double p1 = phase1 - (int64_t)(phase1 * 0.15915494309189535) * 6.283185307179586;
    double p2 = phase2 - (int64_t)(phase2 * 0.15915494309189535) * 6.283185307179586;

    double x2_1 = p1 * p1;
    double cos1 = 1.0 - (x2_1 * 0.5) + (x2_1 * x2_1 * 0.041666666666666664);

    double x2_2 = p2 * p2;
    double cos2 = 1.0 - (x2_2 * 0.5) + (x2_2 * x2_2 * 0.041666666666666664);

    return cos1 + 0.5 * cos2;
}

__global__ void compute_and_find_zeros_kernel(
    double global_start,
    double step,
    uint64_t start_idx,
    uint64_t count,
    double *zeros_out,
    unsigned int *zero_count,
    double *boundary_vals
) {
    uint64_t tid = (uint64_t)blockIdx.x * blockDim.x + threadIdx.x;
    if (tid >= count) return;

    uint64_t idx = start_idx + tid;
    double t1 = global_start + (double)idx * step;
    double v1 = fast_zeta_wave_gpu(t1);

    if (tid == 0) boundary_vals[0] = v1;
    if (tid == count - 1) boundary_vals[1] = v1;

    if (tid < count - 1) {
        double t2 = global_start + (double)(idx + 1) * step;
        double v2 = fast_zeta_wave_gpu(t2);
        if ((v1 > 0.0 && v2 < 0.0) || (v1 < 0.0 && v2 > 0.0)) {
            unsigned int pos = atomicAdd(zero_count, 1U);
            zeros_out[pos] = t1 + (step * 0.5);
        }
    }
}

int cmp_double(const void *a, const void *b) {
    double da = *(const double*)a;
    double db = *(const double*)b;
    return (da > db) - (da < db);
}

uint64_t get_current_offset() {
    FILE *f = fopen(POINTER_FILE, "r");
    if (!f) return 0;
    uint64_t offset = 0;
    if (fscanf(f, "%lu", &offset) != 1) offset = 0;
    fclose(f);
    return offset;
}

// Структура задачи для фонового потока записи на диск
typedef struct {
    int dev_fd;
    uint64_t block_num;
    double start_t;
    double end_t;
    double *buffer;
    uint64_t total_zeros;
    uint64_t write_offset;
    double gpu_calc_time;
    int status; // 0 = OK, 1 = Error
} WriteTask;

void* disk_writer_worker(void *arg) {
    WriteTask *task = (WriteTask*)arg;
    uint64_t size_in_bytes = task->total_zeros * sizeof(double);

    double io_start = omp_get_wtime();

    if (lseek64(task->dev_fd, (__off64_t)task->write_offset, SEEK_SET) < 0) {
        perror("[ОШИБКА I/O] lseek64 на /dev/sdb");
        task->status = 1;
        free(task->buffer);
        return NULL;
    }

    uint64_t written = 0;
    const uint8_t *ptr = (const uint8_t*)task->buffer;
    while (written < size_in_bytes) {
        ssize_t res = write(task->dev_fd, ptr + written, size_in_bytes - written);
        if (res <= 0) {
            perror("[ОШИБКА I/O] write на /dev/sdb");
            task->status = 1;
            free(task->buffer);
            return NULL;
        }
        written += (uint64_t)res;
    }

    fsync(task->dev_fd);
    double io_end = omp_get_wtime();

    uint64_t new_offset = task->write_offset + size_in_bytes;

    FILE *f_ptr = fopen(POINTER_FILE, "w");
    if (f_ptr) {
        fprintf(f_ptr, "%lu\n", new_offset);
        fclose(f_ptr);
    }

    FILE *f_csv = fopen(CSV_FILE, "a");
    if (f_csv) {
        fprintf(f_csv, "%lu;%.1f;%.1f;%lu;%lu\n",
                task->block_num, task->start_t, task->end_t, task->total_zeros, new_offset);
        fclose(f_csv);
    }

    printf("[Блок #%lu] T: %.1f..%.1f | Нулей: %lu (~%.2f МБ) | GPU: %.3fs | Disk I/O: %.3fs | Оффсет: %lu\n",
           task->block_num, task->start_t, task->end_t,
           task->total_zeros, (double)size_in_bytes / (1024.0 * 1024.0),
           task->gpu_calc_time, io_end - io_start, new_offset);
    fflush(stdout);

    free(task->buffer);
    task->status = 0;
    return NULL;
}

int main(int argc, char *argv[]) {
    if (argc != 4) {
        printf("Использование: ./zeta_stress_cuda <стартовый_номер_блока> <tStart> <step>\n");
        printf("Пример:        ./zeta_stress_cuda 36002837 1360567200000.0 2000000.0\n");
        return 1;
    }

    signal(SIGINT, handle_sigint);
    signal(SIGTERM, handle_sigint);

    uint64_t block_num = strtoull(argv[1], NULL, 10);
    double current_t   = atof(argv[2]);
    double batch_step  = atof(argv[3]);

    int num_gpus = 0;
    CUDA_CHECK(cudaGetDeviceCount(&num_gpus));
    if (num_gpus < 2) {
        fprintf(stderr, "Ошибка: Обнаружено %d GPU, требуется 2 (NVIDIA A100).\n", num_gpus);
        return 1;
    }
    num_gpus = 2;

    int dev_fd = open(BLOCK_DEVICE, O_WRONLY);
    if (dev_fd < 0) {
        perror("[ОШИБКА] Не удалось открыть /dev/sdb на запись");
        return 1;
    }

    uint64_t current_offset = get_current_offset();
    uint64_t samples_per_gpu = TOTAL_SAMPLES / num_gpus;

    printf("====================================================================\n");
    printf("=== CUDA-ВЕКТОР v7.0: Persistent Dual A100 Engine + Async Disk I/O ===\n");
    printf("Старт с Блока #%lu | T = %.1f | Шаг батча = %.1f | Сэмплов/батч = %lu\n",
           block_num, current_t, batch_step, TOTAL_SAMPLES);
    printf("Начальное смещение на /dev/sdb: %lu байт\n", current_offset);
    printf("====================================================================\n");
    fflush(stdout);

    // Постоянные ресурсы GPU (выделяются ОДИН РАЗ на все время работы программы)
    cudaStream_t streams[2];
    double *d_zeros[2];
    unsigned int *d_count[2];
    double *d_bounds[2];
    double *h_zeros_pinned[2]; // Pinned memory для максимальной скорости PCIe DMA

    for (int g = 0; g < 2; g++) {
        CUDA_CHECK(cudaSetDevice(g));
        CUDA_CHECK(cudaStreamCreate(&streams[g]));
        CUDA_CHECK(cudaMalloc(&d_zeros[g], MAX_ZEROS_PER_GPU * sizeof(double)));
        CUDA_CHECK(cudaMalloc(&d_count[g], sizeof(unsigned int)));
        CUDA_CHECK(cudaMalloc(&d_bounds[g], 2 * sizeof(double)));
        CUDA_CHECK(cudaMallocHost(&h_zeros_pinned[g], MAX_ZEROS_PER_GPU * sizeof(double)));
    }

    pthread_t writer_thread;
    int has_active_writer = 0;
    WriteTask active_task;
    int exit_code = 0;

    while (!g_stop_requested) {
        double next_t = current_t + batch_step;
        double sample_step = batch_step / (double)TOTAL_SAMPLES;

        double calc_start = omp_get_wtime();

        unsigned int h_counts[2] = {0, 0};
        double h_boundaries[2][2];

        // Параллельный запуск ядер на обеих видеокартах A100
        #pragma omp parallel num_threads(2)
        {
            int g = omp_get_thread_num();
            CUDA_CHECK(cudaSetDevice(g));

            uint64_t start_idx = g * samples_per_gpu;
            uint64_t count = (g == 1) ? (TOTAL_SAMPLES - start_idx) : samples_per_gpu;

            CUDA_CHECK(cudaMemsetAsync(d_count[g], 0, sizeof(unsigned int), streams[g]));

            int threads_per_block = 256;
            int blocks = (int)((count + threads_per_block - 1) / threads_per_block);

            compute_and_find_zeros_kernel<<<blocks, threads_per_block, 0, streams[g]>>>(
                current_t, sample_step, start_idx, count, d_zeros[g], d_count[g], d_bounds[g]
            );

            CUDA_CHECK(cudaMemcpyAsync(&h_counts[g], d_count[g], sizeof(unsigned int), cudaMemcpyDeviceToHost, streams[g]));
            CUDA_CHECK(cudaMemcpyAsync(h_boundaries[g], d_bounds[g], 2 * sizeof(double), cudaMemcpyDeviceToHost, streams[g]));
            CUDA_CHECK(cudaStreamSynchronize(streams[g]));

            if (h_counts[g] >= MAX_ZEROS_PER_GPU) {
                fprintf(stderr, "[ОШИБКА] Переполнение буфера нулей на GPU %d: %u\n", g, h_counts[g]);
                exit(1);
            }

            CUDA_CHECK(cudaMemcpyAsync(h_zeros_pinned[g], d_zeros[g], h_counts[g] * sizeof(double), cudaMemcpyDeviceToHost, streams[g]));
            CUDA_CHECK(cudaStreamSynchronize(streams[g]));

            // Сортировка нулей внутри каждого GPU (параллельно на 2 потоках CPU)
            qsort(h_zeros_pinned[g], h_counts[g], sizeof(double), cmp_double);
        }

        // Проверка стыка между GPU 0 и GPU 1
        int has_seam_zero = 0;
        double seam_zero_val = 0.0;
        double v_last_0 = h_boundaries[0][1];
        double v_first_1 = h_boundaries[1][0];
        if ((v_last_0 > 0.0 && v_first_1 < 0.0) || (v_last_0 < 0.0 && v_first_1 > 0.0)) {
            has_seam_zero = 1;
            seam_zero_val = current_t + (double)(samples_per_gpu - 1) * sample_step + (sample_step * 0.5);
        }

        uint64_t total_zeros = (uint64_t)h_counts[0] + (uint64_t)has_seam_zero + (uint64_t)h_counts[1];
        uint64_t size_in_bytes = total_zeros * sizeof(double);

// Дожидаемся завершения записи ПРЕДЫДУЩЕГО блока на диск перед запуском новой записи
if (has_active_writer) {
pthread_join(writer_thread, NULL);
has_active_writer = 0;
if (active_task.status != 0) {
exit_code = 1;
break;
}
}
if (current_offset + size_in_bytes > MAX_DEVICE_LIMIT_BYTES) {
printf("\n[!!!] КРИТИЧЕСКИЙ ОСТАНОВ: Массив /dev/sdb заполнен до 16.69 ТБ.\n");
exit_code = 2;
break;
}
// Формируем единый буфер для фоновой записи
double *batch_buffer = (double*)malloc(size_in_bytes);
memcpy(batch_buffer, h_zeros_pinned[0], h_counts[0] * sizeof(double));
uint64_t pos = h_counts[0];
if (has_seam_zero) {
batch_buffer[pos++] = seam_zero_val;
}
memcpy(batch_buffer + pos, h_zeros_pinned[1], h_counts[1] * sizeof(double));
double calc_end = omp_get_wtime();
// Запускаем запись текущего блока в фоне, а сами сразу переходим к следующему расчету на GPU!
active_task.dev_fd = dev_fd;
active_task.block_num = block_num;
active_task.start_t = current_t;
active_task.end_t = next_t;
active_task.buffer = batch_buffer;
active_task.total_zeros = total_zeros;
active_task.write_offset = current_offset;
active_task.gpu_calc_time = calc_end - calc_start;
active_task.status = 0;
pthread_create(&writer_thread, NULL, disk_writer_worker, &active_task);
has_active_writer = 1;
current_offset += size_in_bytes;
current_t = next_t;
block_num++;
}
// Ждем завершения последнего фонового сброса на диск при выходе
if (has_active_writer) {
pthread_join(writer_thread, NULL);
}
for (int g = 0; g < 2; g++) {
CUDA_CHECK(cudaSetDevice(g));
CUDA_CHECK(cudaFreeHost(h_zeros_pinned[g]));
CUDA_CHECK(cudaFree(d_zeros[g]));
CUDA_CHECK(cudaFree(d_count[g]));
CUDA_CHECK(cudaFree(d_bounds[g]));
CUDA_CHECK(cudaStreamDestroy(streams[g]));
}
close(dev_fd);
printf("=== Работа CUDA-движка v7.0 корректно завершена ===\n");
return exit_code;
}