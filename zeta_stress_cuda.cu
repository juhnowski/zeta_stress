// /home/ilya/zeta_stress/zeta_stress_cuda.cu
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

const uint64_t MAX_DEVICE_LIMIT_BYTES = 16799350000000ULL;
const uint64_t TOTAL_SAMPLES = 6400000000ULL;
const size_t   MAX_ZEROS_PER_GPU = 50000000ULL;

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

typedef struct __attribute__((packed)) {
    uint64_t t_base;
    uint64_t zero_count;
} BlockHeader;

__device__ __forceinline__ double fast_zeta_wave_gpu(uint64_t t_base, double dt) {
    double t_approx = (double)t_base + dt;
    const double INV_TWO_PI  = 0.15915494309189535;
    const double INV_FOUR_PI = 0.07957747154594767;

    double freq1 = log(t_approx * INV_TWO_PI) * INV_FOUR_PI;
    double freq2 = freq1 * 1.314159;

    double t_hi = (double)(t_base & 0xFFFFFFFF00000000ULL);
    double t_lo = (double)(t_base & 0x00000000FFFFFFFFULL);

    double cyc1 = (t_hi * freq1 - trunc(t_hi * freq1))
                + (t_lo * freq1 - trunc(t_lo * freq1))
                + (dt   * freq1 - trunc(dt   * freq1));

    double cyc2 = (t_hi * freq2 - trunc(t_hi * freq2))
                + (t_lo * freq2 - trunc(t_lo * freq2))
                + (dt   * freq2 - trunc(dt   * freq2));

    return cospi(2.0 * cyc1) + 0.5 * cospi(2.0 * cyc2);
}

__global__ void compute_and_find_zeros_kernel(
    uint64_t t_base,
    double step,
    uint64_t start_idx,
    uint64_t count,
    double *zeros_dt_out,
    unsigned int *zero_count,
    double *boundary_vals
) {
    uint64_t tid = (uint64_t)blockIdx.x * blockDim.x + threadIdx.x;
    if (tid >= count) return;

    uint64_t idx = start_idx + tid;
    double dt1 = (double)idx * step;
    double v1 = fast_zeta_wave_gpu(t_base, dt1);

    if (tid == 0) boundary_vals[0] = v1;
    if (tid == count - 1) boundary_vals[1] = v1;

    if (tid < count - 1) {
        double dt2 = (double)(idx + 1) * step;
        double v2 = fast_zeta_wave_gpu(t_base, dt2);
        if ((v1 > 0.0 && v2 < 0.0) || (v1 < 0.0 && v2 > 0.0)) {
            unsigned int pos = atomicAdd(zero_count, 1U);
            zeros_dt_out[pos] = dt1 + (step * 0.5);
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

typedef struct {
    int dev_fd;
    uint64_t block_num;
    uint64_t start_t;
    uint64_t end_t;
    uint8_t *raw_packet;
    uint64_t packet_bytes;
    uint64_t total_zeros;
    uint64_t write_offset;
    double gpu_calc_time;
    int status;
} WriteTask;

void* disk_writer_worker(void *arg) {
    WriteTask *task = (WriteTask*)arg;

    double io_start = omp_get_wtime();

    if (lseek64(task->dev_fd, (__off64_t)task->write_offset, SEEK_SET) < 0) {
        perror("[ОШИБКА I/O] lseek64 на /dev/sdb");
        task->status = 1;
        free(task->raw_packet);
        return NULL;
    }

    uint64_t written = 0;
    while (written < task->packet_bytes) {
        ssize_t res = write(task->dev_fd, task->raw_packet + written, task->packet_bytes - written);
        if (res <= 0) {
            perror("[ОШИБКА I/O] write на /dev/sdb");
            task->status = 1;
            free(task->raw_packet);
            return NULL;
        }
        written += (uint64_t)res;
    }

    fsync(task->dev_fd);
    double io_end = omp_get_wtime();

    uint64_t new_offset = task->write_offset + task->packet_bytes;

    FILE *f_ptr = fopen(POINTER_FILE, "w");
    if (f_ptr) {
        fprintf(f_ptr, "%lu\n", new_offset);
        fclose(f_ptr);
    }

    FILE *f_csv = fopen(CSV_FILE, "a");
    if (f_csv) {
        fprintf(f_csv, "%lu;%lu;%lu;%lu;%lu\n",
                task->block_num, task->start_t, task->end_t, task->total_zeros, new_offset);
        fclose(f_csv);
    }

    printf("[Блок #%lu] T: %lu..%lu | Нулей: %lu (~%.2f МБ) | GPU: %.3fs | Disk I/O: %.3fs | Оффсет: %lu\n",
           task->block_num, task->start_t, task->end_t,
           task->total_zeros, (double)task->packet_bytes / (1024.0 * 1024.0),
           task->gpu_calc_time, io_end - io_start, new_offset);
    fflush(stdout);

    free(task->raw_packet);
    task->status = 0;
    return NULL;
}

int main(int argc, char *argv[]) {
    if (argc != 4) {
        printf("Использование: ./zeta_stress_cuda <стартовый_номер_блока> <tStart_int> <step_int>\n");
        printf("Пример:        ./zeta_stress_cuda 499999833444 999999666888000000 2000000\n");
        return 1;
    }

    signal(SIGINT, handle_sigint);
    signal(SIGTERM, handle_sigint);

    uint64_t block_num  = strtoull(argv[1], NULL, 10);
    uint64_t current_t  = strtoull(argv[2], NULL, 10);
    uint64_t batch_step = strtoull(argv[3], NULL, 10);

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
    printf("=== CUDA-ВЕКТОР v7.1: High-Precision Dual A100 Engine (up to 10^18) ===\n");
    printf("Старт с Блока #%lu | T = %lu | Шаг батча = %lu | Сэмплов/батч = %lu\n",
           block_num, current_t, batch_step, TOTAL_SAMPLES);
    printf("Начальное смещение на /dev/sdb: %lu байт\n", current_offset);
    printf("====================================================================\n");
    fflush(stdout);

    cudaStream_t streams[2];
    double *d_zeros[2];
    unsigned int *d_count[2];
    double *d_bounds[2];
    double *h_zeros_pinned[2];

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
        uint64_t next_t = current_t + batch_step;
        double sample_step = (double)batch_step / (double)TOTAL_SAMPLES;

        double calc_start = omp_get_wtime();

        unsigned int h_counts[2] = {0, 0};
        double h_boundaries[2][2];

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

            qsort(h_zeros_pinned[g], h_counts[g], sizeof(double), cmp_double);
        }

        int has_seam_zero = 0;
        double seam_zero_dt = 0.0;
        double v_last_0 = h_boundaries[0][1];
        double v_first_1 = h_boundaries[1][0];
        if ((v_last_0 > 0.0 && v_first_1 < 0.0) || (v_last_0 < 0.0 && v_first_1 > 0.0)) {
            has_seam_zero = 1;
            seam_zero_dt = (double)(samples_per_gpu - 1) * sample_step + (sample_step * 0.5);
        }

        uint64_t total_zeros = (uint64_t)h_counts[0] + (uint64_t)has_seam_zero + (uint64_t)h_counts[1];
        uint64_t payload_bytes = total_zeros * sizeof(double);
        uint64_t packet_bytes = sizeof(BlockHeader) + payload_bytes;

        if (has_active_writer) {
            pthread_join(writer_thread, NULL);
            has_active_writer = 0;
            if (active_task.status != 0) {
                exit_code = 1;
                break;
}
}
if (current_offset + packet_bytes > MAX_DEVICE_LIMIT_BYTES) {
printf("\n[!!!] КРИТИЧЕСКИЙ ОСТАНОВ: Массив /dev/sdb заполнен до лимита (~16.80 ТБ).\n");
exit_code = 2;
break;
}
uint8_t *raw_packet = (uint8_t*)malloc(packet_bytes);
BlockHeader header;
header.t_base = current_t;
header.zero_count = total_zeros;
memcpy(raw_packet, &header, sizeof(BlockHeader));
double *dt_dst = (double*)(raw_packet + sizeof(BlockHeader));
memcpy(dt_dst, h_zeros_pinned[0], h_counts[0] * sizeof(double));
uint64_t pos = h_counts[0];
if (has_seam_zero) {
dt_dst[pos++] = seam_zero_dt;
}
memcpy(dt_dst + pos, h_zeros_pinned[1], h_counts[1] * sizeof(double));
double calc_end = omp_get_wtime();
active_task.dev_fd = dev_fd;
active_task.block_num = block_num;
active_task.start_t = current_t;
active_task.end_t = next_t;
active_task.raw_packet = raw_packet;
active_task.packet_bytes = packet_bytes;
active_task.total_zeros = total_zeros;
active_task.write_offset = current_offset;
active_task.gpu_calc_time = calc_end - calc_start;
active_task.status = 0;
pthread_create(&writer_thread, NULL, disk_writer_worker, &active_task);
has_active_writer = 1;
current_offset += packet_bytes;
current_t = next_t;
block_num++;
}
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
printf("=== Работа CUDA-движка v7.1 корректно завершена ===\n");
return exit_code;
}