#!/usr/bin/env bash

# Принудительно используем единый стандарт вывода чисел
export LC_ALL=C

BLOCK_DEVICE="/dev/md0"
POINTER_FILE="riemann_block_pointer.txt"

# Пути к целевым дискам
TARGET1="/mnt/storage_sdb"
TARGET2="/mnt/storage_sdh"

# Размер сырого куска: 50 Гб в байтах
CHUNK_SIZE_BYTES=$(( 50 * 1024 * 1024 * 1024 ))

if [ ! -f "$POINTER_FILE" ]; then
    echo "[ОШИБКА] Файл $POINTER_FILE не найден. Нечего архивировать."
    exit 1
fi

# Получаем точный размер накопленных данных из указателя
TOTAL_DATA_BYTES=$(tr -d '[:space:]' < "$POINTER_FILE")

if (( TOTAL_DATA_BYTES == 0 )); then
    echo "[ИНФО] Объем данных равен 0 байт. Скрипт завершен."
    exit 0
fi

echo "=== ЗАПУСК ПАРАЛЛЕЛЬНОГО СЖАТИЯ И РАЗБИЕНИЯ (ZSTD) ==="
echo "Общий объем сырых данных на RAID-0: $(awk -v b="$TOTAL_DATA_BYTES" 'BEGIN {printf "%.2f", b/(1024^3)}') Гб"

# Вычисляем, сколько полных чанков по 50 Гб нам нужно прочитать
TOTAL_CHUNKS=$(( (TOTAL_DATA_BYTES + CHUNK_SIZE_BYTES - 1) / CHUNK_SIZE_BYTES ))
CURRENT_TARGET="$TARGET1"

for (( chunk_idx=0; chunk_idx<TOTAL_CHUNKS; chunk_idx++ )); do
    # Смещение в байтах для текущего куска
    SEEK_BYTES=$(( chunk_idx * CHUNK_SIZE_BYTES ))
    
    # Размер текущего куска (последний чанк может быть меньше 50 Гб)
    REMAINING_BYTES=$(( TOTAL_DATA_BYTES - SEEK_BYTES ))
    if (( REMAINING_BYTES < CHUNK_SIZE_BYTES )); then
        CURRENT_CHUNK_SIZE=$REMAINING_BYTES
    else
        CURRENT_CHUNK_SIZE=$CHUNK_SIZE_BYTES
    fi

    # Имя выходного архива
    FILE_NAME="riemann_zeros_part_$(printf "%03d" $chunk_idx).bin.zst"
    
    # Проверка свободного места на текущем диске (оставляем запас 10 Гб)
    AVAILABLE_SPACE_KB=$(df -P "$CURRENT_TARGET" | tail -1 | awk '{print $4}')
    
    # Переводим в Кб лимит в 10 Гб (10 * 1024 * 1024 = 10485760 Кб), убираем ULL
    if (( AVAILABLE_SPACE_KB < 10485760 )) && [ "$CURRENT_TARGET" == "$TARGET1" ]; then
        echo "[ИНФО] Диск sdb заполнен. Переключаю трафик на диск sdh ($TARGET2)..."
        CURRENT_TARGET="$TARGET2"
    fi

    FULL_OUTPUT_PATH="${CURRENT_TARGET}/${FILE_NAME}"

    echo "[$(date +%T)] Чанк $((chunk_idx + 1))/$TOTAL_CHUNKS | Чтение смещения: $SEEK_BYTES байт..."
    
    # Потоковый конвейер: dd вырезает 50 Гб из RAID -> zstd жмет на 3 потоках -> пишет на целевой диск
    dd if="$BLOCK_DEVICE" bs=1M skip=$(( SEEK_BYTES / (1024*1024) )) count=$(( CURRENT_CHUNK_SIZE / (1024*1024) )) status=none | \
    zstd -f --fast=3 -T3 -o "$FULL_OUTPUT_PATH"

    # Фикс PIPESTATUS: проверяем коды возврата и dd, и zstd [1]
    if [ "${PIPESTATUS[0]}" -ne 0 ] || [ "${PIPESTATUS[1]}" -ne 0 ]; then
        echo "[КРИТИЧЕСКАЯ ОШИБКА] Сбой конвейера на чанке $chunk_idx!"
        exit 2
    fi

    COMPRESSED_SIZE=$(stat -c%s "$FULL_OUTPUT_PATH")
    echo "       -> Успешно сохранен: $FILE_NAME ($(awk -v s="$COMPRESSED_SIZE" 'BEGIN {printf "%.2f", s/(1024^2)}') Мб)"
done

echo "======================================================="
echo "[УСПЕХ] Все данные сжаты и распределены по дискам sdb и sdh!"
echo "======================================================="
