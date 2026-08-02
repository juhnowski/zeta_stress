#!/usr/bin/env bash

# Принудительно используем единый стандарт вывода чисел
export LC_ALL=C

BLOCK_DEVICE="/dev/md0"
POINTER_FILE="riemann_block_pointer.txt"

# Пути к целевым дискам для архивов
TARGET1="/mnt/storage_sdb"
TARGET2="/mnt/storage_sdh"

# КРИТИЧЕСКАЯ ТОЧКА СВЯЗКИ: пропускаем первые данные (байтное смещение до сегодняшнего перезапуска)
BASE_SEEK_BYTES=2037990030992

# Размер сырого куска: 50 Гб в байтах
CHUNK_SIZE_BYTES=$(( 50 * 1024 * 1024 * 1024 ))

if [ ! -f "$POINTER_FILE" ]; then
    echo "[ОШИБКА] Файл $POINTER_FILE не найден."
    exit 1
fi

# Получаем текущее смещение (куда конвейер успел насчитать на данный момент)
CURRENT_OFFSET=$(tr -d '[:space:]' < "$POINTER_FILE")

# Вычисляем, сколько НОВЫХ байт было сгенерировано сегодня
if (( CURRENT_OFFSET <= BASE_SEEK_BYTES )); then
    echo "[ИНФО] Новых данных еще нет. Текущее смещение ($CURRENT_OFFSET) меньше или равно базовому."
    exit 0
fi

NEW_DATA_BYTES=$(( CURRENT_OFFSET - BASE_SEEK_BYTES ))

echo "=== ЗАПУСК СЖАТИЯ НОВЫХ ДАННЫХ (ZSTD) ==="
echo "Пропускаем ранее выгруженные: $(awk -v b="$BASE_SEEK_BYTES" 'BEGIN {printf "%.2f", b/(1024^3)}') Гб"
echo "Объем НОВЫХ сырых данных для сжатия: $(awk -v b="$NEW_DATA_BYTES" 'BEGIN {printf "%.2f", b/(1024^3)}') Гб"

# Вычисляем количество 50 Гб чанков для новой порции данных
TOTAL_CHUNKS=$(( (NEW_DATA_BYTES + CHUNK_SIZE_BYTES - 1) / CHUNK_SIZE_BYTES ))
CURRENT_TARGET="$TARGET1"

for (( chunk_idx=0; chunk_idx<TOTAL_CHUNKS; chunk_idx++ )); do
    # Физическое смещение на RAID-0 = База + (Индекс Чанка * 50 Гб)
    SEEK_BYTES=$(( BASE_SEEK_BYTES + (chunk_idx * CHUNK_SIZE_BYTES) ))
    
    # Размер текущего куска
    REMAINING_BYTES=$(( CURRENT_OFFSET - SEEK_BYTES ))
    if (( REMAINING_BYTES < CHUNK_SIZE_BYTES )); then
        CURRENT_CHUNK_SIZE=$REMAINING_BYTES
    else
        CURRENT_CHUNK_SIZE=$CHUNK_SIZE_BYTES
    fi

    # Идеальная сквозная нумерация: прибавляем 38 к текущему индексу чанка
    REAL_PART_NUM=$(( chunk_idx + 38 ))
    FILE_NAME="riemann_zeros_part_$(printf "%03d" $REAL_PART_NUM).bin.zst"
    
    # Проверка свободного места на целевом накопителе (в Кб)
    AVAILABLE_SPACE_KB=$(df -P "$CURRENT_TARGET" | tail -1 | awk '{print $4}')
    
    # Если места на sdb меньше 10 Гб (10485760 Кб), переключаемся на sdh
    if (( AVAILABLE_SPACE_KB < 10485760 )) && [ "$CURRENT_TARGET" == "$TARGET1" ]; then
        echo "[ИНФО] Диск sdb заполнен. Переключаю трафик на диск sdh ($TARGET2)..."
        CURRENT_TARGET="$TARGET2"
    fi

    FULL_OUTPUT_PATH="${CURRENT_TARGET}/${FILE_NAME}"

    echo "[$(date +%T)] Чанк $((chunk_idx + 1))/$TOTAL_CHUNKS | Чтение RAID со смещения: $SEEK_BYTES байт..."
    
    # Точечный вырез dd: skip задает стартовую позицию в мегабайтах
    dd if="$BLOCK_DEVICE" bs=1M skip=$(( SEEK_BYTES / (1024*1024) )) count=$(( CURRENT_CHUNK_SIZE / (1024*1024) )) status=none | \
    zstd -f --fast=3 -T3 -o "$FULL_OUTPUT_PATH"

    if [ "${PIPESTATUS[0]}" -ne 0 ] || [ "${PIPESTATUS[1]}" -ne 0 ]; then
        echo "[КРИТИЧЕСКАЯ ОШИБКА] Сбой конвейера на чанке $chunk_idx!"
        exit 2
    fi

    COMPRESSED_SIZE=$(stat -c%s "$FULL_OUTPUT_PATH")
    echo "       -> Успешно сохранен: $FILE_NAME ($(awk -v s="$COMPRESSED_SIZE" 'BEGIN {printf "%.2f", s/(1024^2)}') Мб)"
done

echo "======================================================="
echo "[УСПЕХ] Все новые данные успешно сжаты и изолированы!"
echo "======================================================="
