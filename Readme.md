# Проект Zeta-Stress: Высокопроизводительный конвейер верификации нулей Дзета-функции Римана на 124 ядрах

## 1. Общее описание системы
Проект представляет собой специализированный вычислительный комплекс, написанный на языке **Haskell** и развернутый в изолированной операционной среде **NixOS**. Цель проекта — массовый расчет и верификация нетривиальных нулей дзета-функции Римана (через вещественную Z-функцию Харди) на сверхвысоких высотах ($T \ge 10^{12}$) с параллельным сохранением сырых бинарных данных на дисковый массив.

Программа утилизирует **124 вычислительных ядра CPU** и работает в жестких рамках **950 Гб оперативной памяти** (при общем объеме сервера 990 Гб).

---

## 2. Математические и архитектурные решения

### Метод Одлыжко–Шёнхаге через БПФ (FFT)
Вместо лобового расчета каждой точки, сложность которого растет как $\mathcal{O}(T^{1/2})$, алгоритм разбивает интервалы на крупные блоки. Математическая сумма аппроксимируется рядами Тейлора, а расчет сетки точек сводится к **Дискретному преобразованию Фурье (DFT)**. С помощью низкоуровневой Си-библиотеки **FFTW** вычисляется одно тяжелое БПФ-окно (размером `1 048 576` сэмплов с применением техники *Zero Padding* до ближайшей степени двойки), что мгновенно дает значения функции для всего подблока.

### Ликвидация ленивых задержек (Strict Parallelism)
Классические ленивые списки Haskell генерируются последовательно в один поток, что приводило к простою процессоров. В финальной версии вычисления переведены на строгие параллельные векторы `Data.Vector.Storable` и стратегию `withStrategy (parListChunk 16 rdeepseq)`. Задачи нарезаются на пулы и жестко распределяются планировщиком GHC RTS по всем 124 ядрам одновременно.

### Высокоскоростной бинарный I/O без участия GC
Чтобы Сборщик мусора (Garbage Collector) Haskell не тратил процессорное время на сканирование сотен гигабайт памяти, массивы найденных нулей (вещественные числа типа `Double`, 8 байт на число) сбрасываются из ОЗУ на диск напрямую через Си-указатели `V.unsafeWith` и системный вызов `hPutBuf`. Запись происходит монолитным блоком через буфер вывода в 64 МБ на максимальной скорости шины контроллера.

---

## 3. Отказоустойчивость и управление хранилищем

1. **Абсолютная изоляция (NixOS Flakes):** Проект собирается с помощью LLVM-бэкенда компилятора GHC (`-fllvm`) и флагов оптимизации под конкретную NUMA-архитектуру процессора (`-optc-march=native`).
2. **Аппаратное ускорение хранилища:** 4 пустующих SAS SSD накопителя корпоративного класса (Samsung PM1643a/PM1653) по 1.7 Тб объединены в программный массив **RAID-0** (`/dev/md0`) силами утилиты `mdadm`. Это увеличило скорость дисковых операций почти в 4 раза (~1.5–2 Гб/сек), полностью исключив задержки ввода-вывода.
3. **Автоматическая нарезка томов (Том = 900 Гб):** Haskell-код в реальном времени мониторит размер файлов в папке `/home/ilya/zeta-stress/data/`. Данные автоматически нарезаются на файлы `riemann_zeros_part1.bin`, `riemann_zeros_part2.bin` и т.д. Лимит в 900 Гб гарантирует, что любой из этих файлов без проблем поместится на домашние терабайтные жесткие диски при скачивании по `scp`/`rsync`.
4. **Предохранитель переполнения:** В код встроен жесткий лимит. Как только программа заполнит 9-й файл (суммарно ~8.1 Тб данных) и попытается открыть 10-й, она выдаст предупреждение и безопасно остановит Bash-цикл, предотвратив критический сбой всей ОС из-за нехватки места.

---

## 4. Методология использования полученных файлов для тестирования СХД

Полученные бинарные файлы представляют собой идеальный синтетический материал высокой плотности для стресс-тестирования, бенчмаркинга и валидации промышленных Систем Хранения Данных (СХД). 

Поскольку файлы состоят из идущих подряд 64-битных чисел с плавающей точкой высокой энтропии (хаотичные триллионные мнимые части нулей), они ведут себя как «белый шум» для контроллеров дисковых массивов.

### Способ 1. Тестирование реальной дедупликации и компрессии СХД
Современные СХД (особенно All-Flash массивы от NetApp, PureStorage, Dell EMC) используют встроенное аппаратное сжатие данных «на лету» (Inline Compression) и дедупликацию для экономии места.
* **Суть теста:** Загрузите файлы `riemann_zeros_partX.bin` на тестируемую СХД.
* **Что проверяем:** Так как нули дзета-функции локально хаотичны (модель GUE случайных матриц), они обладают колоссальной информационной энтропией. Они практически **не дедуплицируются** (0% дубликатов на уровне блоков) и сжимаются только специализированными дельта-алгоритмами. Этот тест покажет **худший сценарий (Worst-Case Scenario)** для СХД: насколько сильно просядет производительность процессоров контроллера СХД, когда они попытаются безуспешно сжать несжимаемый 900-гигабайтный поток «чистой математики».

### Способ 2. Стресс-тест последовательного чтения (Sequential Read) на пределе шины
Каждый файл весит 900 Гб, что гарантированно превышает объем RAM-кэша любого коммерческого контроллера СХД (который обычно составляет от 32 до 256 Гб).
* **Суть теста:** Запустите многопоточное чтение файла `riemann_zeros_part1.bin` с помощью утилиты `fio` или скрипта на Python:
  ```bash
  # Пример теста fio для эмуляции чтения 32 потоками без использования кэша ОС
  nix-shell -p fio --run "fio --name=seq_read_test --filename=data/riemann_zeros_part1.bin --rw=read --bs=1M --direct=1 --numjobs=32 --time_based --runtime=600 --group_reporting"
  ```
* **Что проверяем:** СХД будет вынуждена непрерывно читать данные напрямую со слоя Flash-памяти (SSD), полностью минуя кэш. Это позволит измерить чистую, честную пропускную способность (Throughput в Мб/с) контроллеров и стабильность задержек (Latency) при многочасовой максимальной нагрузке.

### Способ 3. Валидация алгоритмов предвыборки (Read-Ahead / Prefetch) СХД
Числа в бинарном файле идут строго по возрастанию аргумента $t$. Это создает идеальный паттерн строго последовательного доступа на уровне байтов.
* **Суть теста:** Проверяется скорость чтения небольшими блоками (например, по 4Кб или 8Кб), но строго последовательно.
* **Что проверяем:** Интеллектуальные контроллеры СХД должны мгновенно распознать этот паттерн и активировать алгоритм *Prefetch* (начнут заранее подгружать следующие блоки из SSD в кэш контроллера до того, как их запросит процессор). Если СХД умная — скорость чтения файлов с нулями будет близка к теоретическому максимуму. Если алгоритм предвыборки в прошивке СХД написан плохо — вы увидите сильные просадки и скачки задержек (latency spikes).

### Способ 4. Тестирование стабильности пропускной способности сети (SAN/NAS)
Перенос файлов размером 900 Гб по протоколам iSCSI, Fibre Channel, NFS или SMB на домашние хранилища — это отличный тест для сетевой инфраструктуры.
* **Суть теста:** Длительное копирование томов через `rsync` или `scp`.
* **Что проверяем:** Позволяет выявить скрытый перегрев сетевых карт (NIC), стабильность буферов коммутаторов и пропускную способность сетевых стыков при многочасовой непрерывной передаче монолитного неразрывного трафика Big Data.

# Для с версии
```bash
gcc -O3 -march=znver2 -ftree-vectorize -ffast-math -fopenmp -fno-trapping-math -funroll-loops zeta_stress.c -o zeta_stress -lm
echo "0" > riemann_block_pointer.txt
./zeta_stress 1 1000000000000.0 1000000010000.0
./ZetaValidator
```


# Стартовые параметры проекта Zeta-Stress (от 1 триллиона)
```bash
nix-shell -p tmux --run "tmux new-session -A -s zeta"
./run_pipeline.sh
```

# Команда для чтения первых 10 нулей прямо из сырого диска:bash# Читаем первые 80 байт (10 нулей по 8 байт) с самого начала устройства /dev/md0
```bash
sudo od -An -t fD -N 80 /dev/md0
```
# Прогресс
```bash
./check_progress.sh
```

# выкачать накопленные гигабайты:
```bash
# Читаем строго тот объем, который записан (берем размер из riemann_block_pointer.txt)
# Пример для выкачивания первых 10 Гб сгенерированных нулей в монолитный файл
ssh ilya@<ip_сервера> "sudo dd if=/dev/md0 bs=1M count=10000 status=progress" > my_riemann_zeros_triLLion.bin
```

# Агрегация нулей по блокам
в файле:
```bash
riemann_chunks_summary.csv
```

# Для Haskell версии
# Построение
```bash
nix build
```

# Запуск
```bash
nix-shell -p tmux --run "tmux new-session -A -s zeta '
  START=1000000000000
  STEP=50000000
  BLOCK_NUM=1
  
  if [ ! -f riemann_chunks_summary.csv ]; then
    echo \"block_number;t_start;t_end;zeros_count\" > riemann_chunks_summary.csv
  fi

  while true; do
    END=\$((START + STEP))
    ./result/bin/zeta_stress \$BLOCK_NUM \$START \$END +RTS -N124 -M950G -A128m -RTS
    START=\$END
    BLOCK_NUM=\$((BLOCK_NUM + 1))
    sleep 0.1
  done
'"
```
## Для отладки:
```bash
nix-shell -p tmux --run "tmux new-session -A -s zeta '
  START=1000000000000
  STEP=10000
  BLOCK_NUM=1
  
  if [ ! -f riemann_chunks_summary.csv ]; then
    echo \"block_number;t_start;t_end;zeros_count\" > riemann_chunks_summary.csv
  fi

  while true; do
    END=\$((START + STEP))
    ./result/bin/zeta_stress \$BLOCK_NUM \$START \$END +RTS -N124 -M950G -A128m -RTS
    START=\$END
    BLOCK_NUM=\$((BLOCK_NUM + 1))
    sleep 0.2
  done
'"
```


# Подключиться к расчету
```bash
nix-shell -p tmux --run "tmux a -t zeta"
```
# Остановить расчет
Подключиться к расчету и нажать Ctrl+C

# Отключаться от рассчета
в сессии tmux с помощью Ctrl + B, затем D

# Посмотреть
```bash
nix develop -c python -c 'import struct; f=open("data/riemann_zeros_part1.bin","rb"); f.seek(-80, 2); data=f.read(80); print([f"{x:.4f}" for x in struct.unpack("10d", data)])'
```
# Мониторинг нагрузки
```bash
nix-shell -p bottom --run "btm -c"
```
# Хранилище
```bash
sudo nix-shell -p mdadm
sudo mdadm --create --verbose /dev/md0 --level=0 --raid-devices=5 /dev/sdb /dev/sdc /dev/sdd /dev/sde /dev/sdh
mkfs.ext4 -F /dev/md0
exit
```
присоединяем хранилище
```bash
mkdir -p /home/ilya/zeta-stress/data
sudo mount /dev/md0 /home/ilya/zeta-stress/data
sudo chown -R ilya:users /home/ilya/zeta-stress/data
```
смотрим свободное место
```bash
df -h /home/ilya/zeta-stress/data
```

# 31.07.2026 Произошел ребут сервера
```bash
split_and_compress.sh
```
считывает данные с диска и сохраняет их на 2 выделенных диска под сжатые данные

```bash
tail -n 1 /home/ilya/zeta-stress/riemann_chunks_summary.csv
```
# фиксим рейд
```bash
# Вызовите встроенный сканер (если mdadm нет в профиле, запустите через nix-shell)
nix-shell -p mdadm --run "sudo mdadm --detail /dev/md0" | grep UUID
```
Откройте ваш бесконечный скрипт run_pipeline.sh в текстовом редакторе и измените конфигурационные переменные в самом начале файла строго на следующие значения:

```bash
START_T=1088542150000.0  # Конечная точка блока 8854216
STEP=10000.0
BLOCK_NUM=8854217        # Номер следующего по порядку блока
```
Данные продолжают писаться на диск не перетирая предыдущие
```bash
./check_eta.sh
```
Вы можете запускать его прямо параллельно с расчетами — он просто срежет накопленный на текущую секунду кусок дельты и превратит в .zst. Для запуска используйте sudo:
```bash
sudo ./split_and_compress_next.sh
```

# 15.12.2026
Решил продолжить вычисления
значение
```bash
[root@nixos:/home/ilya/zeta-stress]# tail -n 1 /home/ilya/zeta-stress/riemann_chunks_summary.csv
11786582;1117865800000.0;1117865810000.0;28960;2716379978632
```
Сделайте резервную копию указателя (на случай непредвиденного сбоя):
```bash
cp /home/ilya/zeta-stress/riemann_block_pointer.txt /home/ilya/zeta-stress/riemann_block_pointer.txt.bak
```
звауск
```bash
cd /home/ilya/zeta-stress
nix-shell -p tmux --run "tmux new -s zeta"
./run_pipeline.sh
```
вернуться к сессии
```bash
nix-shell -p tmux --run "tmux attach -t zeta"
```
запустил
```bash
[root@nixos:/home/ilya/zeta-stress]# ./check_progress.sh
=== МОНИТОРИНГ ПРОГРЕССА СХД ZETA-STRESS ===
Вычислено нулей дзета-функции:  339558324680
./check_progress.sh: строка 42: printf: 2529.91: недопустимое число
Записано данных на RAID-0:      2529,00 Гб из 8100,00 Гб
./check_progress.sh: строка 43: printf: 5570.09: недопустимое число
Осталось свободного места:     5570,00 Гб
Текущий прогресс проекта:       31.2334%
[============>...........................]
============================================
```

Добавил остановку
```bash
if [ "$BLOCK_NUM" -ge 36000001 ]; then
    echo "[ФИНИШ] Достигнута точка стыка с сервером .233 (Блок 36000000)."
    break
fi
```

# Для второго сервера
```bash
START_T=1360000000000.0  # Точная точка стыка (1.36e12)
STEP=10000.0
BLOCK_NUM=36000001       # Сквозной номер блока
```
компиляция
```bash
NIXPKGS_ALLOW_UNFREE=1 nix-shell -p cudaPackages.cudatoolkit gcc --run \
  "nvcc -O3 -arch=sm_80 -Xcompiler -fopenmp zeta_stress_cuda.cu -o zeta_stress_cuda"
```
Чтобы создать зашифрованную файловую систему целиком в оперативной памяти
```bash
mkdir -p /dev/shm/.vault_cipher /mnt/secure_work
mount -t tmpfs -o size=8G,mode=0700 tmpfs /dev/shm/.vault_cipher
nix-shell -p gocryptfs --run "gocryptfs -init /dev/shm/.vault_cipher && gocryptfs /dev/shm/.vault_cipher /mnt/secure_work"
cd /mnt/secure_work

NIXPKGS_ALLOW_UNFREE=1 nix-shell -p cudaPackages_13_0.cudatoolkit gcc --run \
  "nvcc -O3 -arch=sm_80 -cudart static -Xcompiler -fopenmp -lpthread -L/run/opengl-driver/lib -Xlinker -rpath=/run/opengl-driver/lib /mnt/secure_work/zeta_stress/zeta_stress_cuda.cu -o /root/zeta_stress_cuda"


cd /root && nix-shell -p tmux --run "tmux new -s zeta_cuda"
nix-shell -p tmux --run "tmux attach -t zeta_cuda"

```

заблокировать и полностью стереть из памяти после работы:
```bash
umount /mnt/secure_work
umount /dev/shm/.vault_cipher
rm -rf /dev/shm/.vault_cipher /mnt/secure_work
```

Нагрузка на диск /dev/sdb в реальном времени (МБ/с и %util)
```bash
nix-shell -p sysstat --run "iostat -xm /dev/sdb 1 3"
```

Снимок утилизации GPU, скорости диска и лога блоков
```bash
nvidia-smi --query-gpu=index,name,utilization.gpu,utilization.memory,memory.used,power.draw,temperature.gpu --format=csv
echo "=== Последние 3 макро-блока (скорость GPU vs Disk I/O) ==="
tail -n 3 /root/riemann_chunks_summary.csv
```

Посмотреть точное время GPU vs Disk I/O в логе tmux:
```bash
nix-shell -p tmux --run "tmux capture-pane -pt zeta_cuda | tail -n 5"
```

# 17.12.2026
- Финальное смещение: 16 689 989 958 008 байт (~16.69 ТБ / 15.18 ТиБ) — остановился ровно за 10 МБ до заданного порога 16 690 000 000 000, как и было заложено в логике защиты.
- Количество вычисленных нулей: ровно 2 086 248 744 751 (~2.086 триллиона нулей) в 349 117 макро-блоках.
- Достигнутая высота по t: от 1 360 000 000 000.0 до 2 051 491 200 000.0 (2.05 × 10¹²).
- Целостность метаданных: riemann_block_pointer.txt побайтово совпадает с последней строкой riemann_chunks_summary.csv (36349117).

Постоянный, неизменяемый путь к 15.3 ТБ массиву с 2.086 триллиона нулей:

20.12.2026
Построение
```bash
NIXPKGS_ALLOW_UNFREE=1 nix-shell -p cudaPackages.cudatoolkit gcc --run '
  nvcc -O3 -arch=sm_80 -Xcompiler "-fopenmp" zeta_stress_cuda.cu -o zeta_stress_cuda
'
```



```bash
nix-shell -p tmux --run '
  TMPDIR=/tmp tmux new-session -d -s zeta_v71 "
    LD_LIBRARY_PATH=\"/run/opengl-driver/lib:\$LD_LIBRARY_PATH\" \
    ./zeta_stress_cuda 499999833444 999999666888000000 2000000 2>&1 | tee -a zeta_v71.log
  "
  tmux set-option -t zeta_v71 remain-on-exit on
'
```
Присоедениться
```bash
nix-shell -p tmux --run "tmux attach -t zeta_v71"
```
Прогресс в логе
```bash
tail -f zeta_v71.log
```
Быстрый расчёт процента заполнения диска
```bash
awk '{printf "Записано: %.2f ТБ / 16.80 ТБ (%.2f%%)\n", $1/1e12, ($1/16799350000000)*100}' riemann_block_pointer.txt
```