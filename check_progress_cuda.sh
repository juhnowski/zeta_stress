# /root/check_progress_cuda.sh
#!/usr/bin/env bash
export LC_NUMERIC=C

CSV_FILE="/root/riemann_chunks_summary.csv"
LIMIT_BYTES=16690000000000

if [ ! -f "$CSV_FILE" ]; then
    echo "Файл $CSV_FILE еще не создан."
    exit 1
fi

LAST_LINE=$(tail -n 1 "$CSV_FILE")
BLOCK_NUM=$(echo "$LAST_LINE" | cut -d';' -f1)
END_T=$(echo "$LAST_LINE" | cut -d';' -f3)
OFFSET=$(echo "$LAST_LINE" | cut -d';' -f5)

ZEROS=$((OFFSET / 8))
USED_GB=$(awk -v o="$OFFSET" 'BEGIN {printf "%.2f", o / 1000000000}')
LIMIT_GB=$(awk -v l="$LIMIT_BYTES" 'BEGIN {printf "%.2f", l / 1000000000}')
FREE_GB=$(awk -v l="$LIMIT_BYTES" -v o="$OFFSET" 'BEGIN {printf "%.2f", (l - o) / 1000000000}')
PERCENT=$(awk -v o="$OFFSET" -v l="$LIMIT_BYTES" 'BEGIN {printf "%.4f", (o / l) * 100}')
FILLED=$(awk -v p="$PERCENT" 'BEGIN {printf "%d", (p / 100) * 40}')

BAR=""
for ((i=0; i<40; i++)); do
    if [ $i -lt $FILLED ]; then BAR+="=";
    elif [ $i -eq $FILLED ]; then BAR+=">";
    else BAR+="."; fi
done

echo "=== МОНИТОРИНГ ПРОГРЕССА СХД ZETA-STRESS (233 / 2x A100) ==="
echo "Последний макро-блок:           $BLOCK_NUM (T = $END_T)"
echo "Вычислено нулей дзета-функции:  $ZEROS"
echo "Записано данных на /dev/sdb:    $USED_GB Гб из $LIMIT_GB Гб"
echo "Осталось свободного места:      $FREE_GB Гб"
echo "Текущий прогресс проекта:       $PERCENT%"
echo "[$BAR]"
echo "=========================================================="

