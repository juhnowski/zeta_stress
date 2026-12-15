# /root/run_pipeline_cuda.sh
#!/usr/bin/env bash
export LC_NUMERIC=C

CSV_FILE="/root/riemann_chunks_summary.csv"
STEP="2000000.0" # 10x шаг под 6.4 млрд сэмплов (плотность сетки 1-в-1)

if [ -f "$CSV_FILE" ] && [ -s "$CSV_FILE" ]; then
    LAST_LINE=$(tail -n 1 "$CSV_FILE")
    LAST_BLOCK=$(echo "$LAST_LINE" | cut -d';' -f1)
    START_T=$(echo "$LAST_LINE" | cut -d';' -f3)
    BLOCK_NUM=$((LAST_BLOCK + 1))
else
    START_T="1360000000000.0"
    BLOCK_NUM=36000001
fi

echo "=== ЗАПУСК PERSISTENT CUDA-КОНВЕЙЕРА ZETA-STRESS v7.0 (2x A100) ==="
echo "Авто-продолжение с Блока #${BLOCK_NUM}, T = ${START_T}"

./zeta_stress_cuda "$BLOCK_NUM" "$START_T" "$STEP"