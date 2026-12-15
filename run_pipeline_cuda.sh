# /home/ilya/zeta-stress/run_pipeline.sh
#!/usr/bin/env bash

START_T=1360000000000.0  # Точка стыка без дыр с 229-м сервером
STEP=200000.0            # 20x шаг под 640M сэмплов (плотность сетки 1-в-1)
BLOCK_NUM=36000001       # Начальный номер макро-блока на 233-м сервере

echo "=== ЗАПУСК CUDA-КОНВЕЙЕРА ZETA-STRESS (2x NVIDIA A100) ==="

while true; do
    END_T=$(awk -v start="$START_T" -v step="$STEP" 'BEGIN {printf "%.1f", start + step}')
    
    echo -e "\n[$(date +%T)] >>> Расчет Макро-блока №${BLOCK_NUM} (Интервал: $START_T — $END_T) ..."
    
    ./zeta_stress_cuda "$BLOCK_NUM" "$START_T" "$END_T"
    STATUS=$?
    
    if [ $STATUS -eq 2 ]; then
        echo "[СТОП] Достигнут жесткий лимит 16.69 ТБ на /dev/sdb. Пайплайн завершен."
        break
    fi
    
    if [ $STATUS -ne 0 ]; then
        echo "[ОШИБКА] Сбой выполнения на Макро-блоке №${BLOCK_NUM}."
        break
    fi
    
    START_T=$END_T
    BLOCK_NUM=$((BLOCK_NUM + 1))
done
