// /home/ilya/zeta-stress/zeta_stress_cuda.cu
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <omp.h>
#include <fcntl.h>
#include <unistd.h>
#include <string.h>
#include <stdint.h>
#include <cuda_runtime.h>

#define BLOCK_DEVICE "/dev/sdb"
#define POINTER_FILE "riemann_block_pointer.txt"
#define CSV_FILE     "riemann_chunks_summary.csv"

// 16.69 ТБ (запас ~109 ГБ от физического размера /dev/sdb = 16799395479552 байт)
const uint64_t MAX_DEVICE_LIMIT_BYTES = 16690000000000ULL;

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

int main(int argc, char *argv[]) {
    if (argc != 4) {
        printf("Ошибка: Передайте аргументы: ./zeta_stress_cuda <номер_блока> <tStart> <tEnd>\n");
        return 1;
    }

    char *block_num_str = argv[1];
    double global_start = atof(argv[2]);
    double global_end   = atof(argv[3]);
    uint64_t current_offset = get_current_offset();

    int num_gpus = 0;
    CUDA_CHECK(cudaGetDeviceCount(&num_gpus));
    if (num_gpus < 2) {
        fprintf(stderr, "Ошибка: Обнаружено %d GPU, требуется минимум 2 (NVIDIA A100).\n", num_gpus);
        return 1;
    }
    num_gpus = 2;

    // 640 000 000 сэмплов на батч (в 20x больше базового; при STEP=200000.0 шаг сетки идентичен)
    uint64_t total_samples = 640000000ULL;
    double step = (global_end - global_start) / (double)total_samples;
    uint64_t samples_per_gpu = total_samples / num_gpus;

    printf("=== CUDA-ВЕКТОР v6.1: Dual NVIDIA A100 (Макро-батч 640M) ===\n");
    printf("Всего сэмплов на макро-батч: %lu (по %lu на GPU)\n", total_samples, samples_per_gpu);
    fflush(stdout);

    double start_time = omp_get_wtime();

    double *h_zeros[2];
    unsigned int h_counts[2] = {0, 0};
    double h_boundaries[2][2];

    #pragma omp parallel num_threads(2)
    {
        int gpu_id = omp_get_thread_num();
        CUDA_CHECK(cudaSetDevice(gpu_id));

        cudaStream_t stream;
        CUDA_CHECK(cudaStreamCreate(&stream));

        uint64_t start_idx = gpu_id * samples_per_gpu;
        uint64_t count = (gpu_id == 1) ? (total_samples - start_idx) : samples_per_gpu;

        // Буфер с запасом под 10 млн нулей на GPU (80 МБ VRAM)
        size_t max_zeros_bytes = 10000000ULL * sizeof(double);
        double *d_zeros = NULL;
        unsigned int *d_count = NULL;
        double *d_bounds = NULL;

        CUDA_CHECK(cudaMallocAsync(&d_zeros, max_zeros_bytes, stream));
        CUDA_CHECK(cudaMallocAsync(&d_count, sizeof(unsigned int), stream));
        CUDA_CHECK(cudaMallocAsync(&d_bounds, 2 * sizeof(double), stream));
        CUDA_CHECK(cudaMemsetAsync(d_count, 0, sizeof(unsigned int), stream));

        int threads_per_block = 256;
        int blocks = (int)((count + threads_per_block - 1) / threads_per_block);

        compute_and_find_zeros_kernel<<<blocks, threads_per_block, 0, stream>>>(
            global_start, step, start_idx, count, d_zeros, d_count, d_bounds
        );

        CUDA_CHECK(cudaMemcpyAsync(&h_counts[gpu_id], d_count, sizeof(unsigned int), cudaMemcpyDeviceToHost, stream));
        CUDA_CHECK(cudaMemcpyAsync(h_boundaries[gpu_id], d_bounds, 2 * sizeof(double), cudaMemcpyDeviceToHost, stream));
        CUDA_CHECK(cudaStreamSynchronize(stream));

        h_zeros[gpu_id] = (double*)malloc(h_counts[gpu_id] * sizeof(double));
        CUDA_CHECK(cudaMemcpyAsync(h_zeros[gpu_id], d_zeros, h_counts[gpu_id] * sizeof(double), cudaMemcpyDeviceToHost, stream));
        CUDA_CHECK(cudaStreamSynchronize(stream));

        qsort(h_zeros[gpu_id], h_counts[gpu_id], sizeof(double), cmp_double);

        CUDA_CHECK(cudaFreeAsync(d_zeros, stream));
        CUDA_CHECK(cudaFreeAsync(d_count, stream));
        CUDA_CHECK(cudaFreeAsync(d_bounds, stream));
        CUDA_CHECK(cudaStreamDestroy(stream));
    }

    int has_seam_zero = 0;
    double seam_zero_val = 0.0;
    double v_last_0 = h_boundaries[0][1];
    double v_first_1 = h_boundaries[1][0];
    if ((v_last_0 > 0.0 && v_first_1 < 0.0) || (v_last_0 < 0.0 && v_first_1 > 0.0)) {
        has_seam_zero = 1;
        seam_zero_val = global_start + (double)(samples_per_gpu - 1) * step + (step * 0.5);
    }

    uint64_t total_zeros = (uint64_t)h_counts[0] + (uint64_t)has_seam_zero + (uint64_t)h_counts[1];
    double *global_buffer = (double*)malloc(total_zeros * sizeof(double));

    memcpy(global_buffer, h_zeros[0], h_counts[0] * sizeof(double));
    uint64_t pos = h_counts[0];
    if (has_seam_zero) {
        global_buffer[pos++] = seam_zero_val;
    }
    memcpy(global_buffer + pos, h_zeros[1], h_counts[1] * sizeof(double));

    free(h_zeros[0]);
    free(h_zeros[1]);

    double calc_end_time = omp_get_wtime();
    uint64_t size_in_bytes = total_zeros * sizeof(double);

    if (current_offset + size_in_bytes > MAX_DEVICE_LIMIT_BYTES) {
        printf("\n[!!!] КРИТИЧЕСКИЙ ОСТАНОВ: Массив /dev/sdb заполнен до 16.69 ТБ.\n");
        free(global_buffer);
        return 2;
    }

    int dev_fd = open(BLOCK_DEVICE, O_WRONLY);
    if (dev_fd >= 0) {
        lseek64(dev_fd, (__off64_t)current_offset, SEEK_SET);
        write(dev_fd, global_buffer, size_in_bytes);
        fsync(dev_fd);
        close(dev_fd);
    } else {
        perror("[ОШИБКА] Не удалось открыть /dev/sdb на запись");
        free(global_buffer);
        return 1;
    }

    uint64_t new_offset = current_offset + size_in_bytes;
    FILE *f_ptr = fopen(POINTER_FILE, "w");
    if (f_ptr) { fprintf(f_ptr, "%lu\n", new_offset); fclose(f_ptr); }

    FILE *f_csv = fopen(CSV_FILE, "a");
    if (f_csv) {
        fprintf(f_csv, "%s;%.1f;%.1f;%lu;%lu\n", block_num_str, global_start, global_end, total_zeros, new_offset);
        fclose(f_csv);
    }

    printf("========================================\n");
    printf("Блок №%s успешно записан движком CUDA v6.1!\n", block_num_str);
    printf("Вычисление на 2x A100 заняло: %.4f сек. (GPU0: %u, GPU1: %u)\n",
           calc_end_time - start_time, h_counts[0], h_counts[1]);
    printf("Найдено уникальных нулей: %lu (~%.2f МБ)\n", total_zeros, (double)size_in_bytes / (1024.0 * 1024.0));
    printf("Смещение на /dev/sdb: %lu байт\n", new_offset);
    printf("========================================\n");

    free(global_buffer);
    return 0;
}
