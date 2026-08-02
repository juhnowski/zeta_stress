# Забираем файлы с сервера
Перед тем как форматировать sdb и sdh, нужно на 100% убедиться, что они не являются частью нашего активного RAID-0 массива /dev/md0
```bash
[ilya@nixos:~/zeta-stress]$ NIXPKGS_ALLOW_UNFREE=1 nix-shell -p storcli --run "sudo storcli /c0 show"
these 2 derivations will be built:
  /nix/store/dzh4x75hga85nny9sgmiy8qwl9x8m8yz-source.drv
  /nix/store/5506ysngn1494f75p25w8pjaznl6fzq5-storcli-7.3103.00.drv
these 5 paths will be fetched (6.6 MiB download, 20.0 MiB unpacked):
  /nix/store/qqqxs54l69krn85vfvm4xhlbq6g5s5y5-glibc-locales-2.42-67
  /nix/store/31ll1161qkccxk5c0hjqk0mmh1y7d5sb-lua-5.4.7
  /nix/store/l9bz79vw3k5h65dq94azlji5n5iisa7h-rpm-4.20.1
  /nix/store/0cs7l022767vm9gcah1d8jfnqzmxarxc-rpm-sequoia-1.10.0
  /nix/store/mskisg9asiaxnn76s3zlgh8i7d91s1wx-rpmextract
copying path '/nix/store/31ll1161qkccxk5c0hjqk0mmh1y7d5sb-lua-5.4.7' from 'https://cache.nixos.org'...
copying path '/nix/store/0cs7l022767vm9gcah1d8jfnqzmxarxc-rpm-sequoia-1.10.0' from 'https://cache.nixos.org'...
copying path '/nix/store/qqqxs54l69krn85vfvm4xhlbq6g5s5y5-glibc-locales-2.42-67' from 'https://cache.nixos.org'...
building '/nix/store/dzh4x75hga85nny9sgmiy8qwl9x8m8yz-source.drv'...
copying path '/nix/store/l9bz79vw3k5h65dq94azlji5n5iisa7h-rpm-4.20.1' from 'https://cache.nixos.org'...
structuredAttrs is enabled

trying https://docs.broadcom.com/docs-and-downloads/host-bus-adapters/host-bus-adapters-common-files/sas_sata_nvme_12g_p32/STORCLI_SAS3.5_P32.zip
copying path '/nix/store/mskisg9asiaxnn76s3zlgh8i7d91s1wx-rpmextract' from 'https://cache.nixos.org'...
  % Total    % Received % Xferd  Average Speed  Time    Time    Time   Current
                                 Dload  Upload  Total   Spent   Left   Speed
100 35.57M 100 35.57M   0      0  5.23M      0   00:06   00:06         164.5k
unpacking source archive /build/STORCLI_SAS3.5_P32.zip
building '/nix/store/5506ysngn1494f75p25w8pjaznl6fzq5-storcli-7.3103.00.drv'...
Running phase: unpackPhase
./opt/MegaRAID/storcli/storcli
./opt/MegaRAID/storcli/storcli64
16698 blocks
Running phase: updateAutotoolsGnuConfigScriptsPhase
Running phase: installPhase
Generating detailed summary of the adapter, it may take a while to complete.

CLI Version = 007.3103.0000.0000 Aug 22, 2024
Operating system = Linux 6.18.36
Controller = 0
Status = Success
Description = None

Product Name = MegaRAID 9560-16i 8GB
Serial Number = SPC1323472
SAS Address =  500062b20b436440
PCI Address = 00:31:00:00
System Time = 07/31/2026 20:05:29
Mfg. Date = 04/16/22
Controller Time = 07/31/2026 17:05:29
FW Package Build = 52.29.0-5442
BIOS Version = 7.29.00.0_0x071D0000
FW Version = 5.290.02-3997
Driver Name = megaraid_sas
Driver Version = 07.734.00.00-rc1
Current Personality = RAID-Mode 
Vendor Id = 0x1000
Device Id = 0x10E2
SubVendor Id = 0x1000
SubDevice Id = 0x4000
Host Interface = PCI-E
Device Interface = SAS-12G
Bus Number = 49
Device Number = 0
Function Number = 0
Domain ID = 0
Security Protocol = None
JBOD Drives = 9

JBOD LIST :
=========

------------------------------------------------------------------------------------------
ID EID:Slt DID State Intf Med       Size SeSz Model                      Vendor   Port    
------------------------------------------------------------------------------------------
 0 252:0    66 Onln  SAS  SSD   1.746 TB 512B MZILT1T9HBJR/007           SAMSUNG  C0.0 x1 
 1 252:1    67 Onln  SAS  SSD   1.746 TB 512B MZILT1T9HBJR/007           SAMSUNG  C0.0 x1 
 2 252:2    69 Onln  SAS  SSD   1.746 TB 512B MZILT1T9HBJR/007           SAMSUNG  C0.0 x1 
 3 252:3    68 Onln  SAS  SSD   1.746 TB 512B MZILT1T9HBJR/007           SAMSUNG  C0.0 x1 
 4 252:4    64 Onln  SAS  SSD   1.746 TB 512B MZILT1T9HBJR/007           SAMSUNG  C0.1 x1 
 5 252:5    36 Onln  SAS  SSD   1.746 TB 512B MZILT1T9HBJR/007           SAMSUNG  C0.1 x1 
 6 252:6    35 Onln  SAS  SSD   1.746 TB 512B MZILT1T9HBJR/007           SAMSUNG  C0.1 x1 
12 252:12   74 Onln  SATA SSD 447.130 GB 512B SAMSUNG MZ7LH480HAHQ-00005 ATA      C1.1 x1 
13 252:13   75 Onln  SATA SSD 447.130 GB 512B SAMSUNG MZ7LH480HAHQ-00005 ATA      C1.1 x1 
------------------------------------------------------------------------------------------

ID=JBOD Target ID|EID=Enclosure Device ID|Slt=Slot No|DID=Device ID|Onln=Online
Offln=Offline|Intf=Interface|Med=Media Type|SeSz=Sector Size
SED=Self Encryptive Drive|PI=Protection Info|Sp=Spun|U=Up|D=Down

Physical Drives = 9

PD LIST :
=======

----------------------------------------------------------------------------------------
EID:Slt DID State DG       Size Intf Med SED PI SeSz Model                      Sp Type 
----------------------------------------------------------------------------------------
252:0    66 Onln  -    1.746 TB SAS  SSD Y   N  512B MZILT1T9HBJR/007           U  JBOD 
252:1    67 Onln  -    1.746 TB SAS  SSD Y   N  512B MZILT1T9HBJR/007           U  JBOD 
252:2    69 Onln  -    1.746 TB SAS  SSD Y   N  512B MZILT1T9HBJR/007           U  JBOD 
252:3    68 Onln  -    1.746 TB SAS  SSD Y   N  512B MZILT1T9HBJR/007           U  JBOD 
252:4    64 Onln  -    1.746 TB SAS  SSD Y   N  512B MZILT1T9HBJR/007           U  JBOD 
252:5    36 Onln  -    1.746 TB SAS  SSD Y   N  512B MZILT1T9HBJR/007           U  JBOD 
252:6    35 Onln  -    1.746 TB SAS  SSD Y   N  512B MZILT1T9HBJR/007           U  JBOD 
252:12   74 Onln  -  447.130 GB SATA SSD N   N  512B SAMSUNG MZ7LH480HAHQ-00005 U  JBOD 
252:13   75 Onln  -  447.130 GB SATA SSD N   N  512B SAMSUNG MZ7LH480HAHQ-00005 U  JBOD 
----------------------------------------------------------------------------------------

EID=Enclosure Device ID|Slt=Slot No|DID=Device ID|DG=DriveGroup
DHS=Dedicated Hot Spare|UGood=Unconfigured Good|GHS=Global Hotspare
UBad=Unconfigured Bad|Sntze=Sanitize|Onln=Online|Offln=Offline|Intf=Interface
Med=Media Type|SED=Self Encryptive Drive|PI=PI Eligible
SeSz=Sector Size|Sp=Spun|U=Up|D=Down|T=Transition|F=Foreign
UGUnsp=UGood Unsupported|UGShld=UGood shielded|HSPShld=Hotspare shielded
CFShld=Configured shielded|Cpybck=CopyBack|CBShld=Copyback Shielded
UBUnsp=UBad Unsupported|Rbld=Rebuild

Enclosures = 1

Enclosure LIST :
==============

------------------------------------------------------------------------
EID State Slots PD PS Fans TSs Alms SIM Port# ProdID     VendorSpecific 
------------------------------------------------------------------------
252 OK       16  9  0    0   0    0   0 -     VirtualSES                
------------------------------------------------------------------------

EID=Enclosure Device ID | PD=Physical drive count | PS=Power Supply count
TSs=Temperature sensor count | Alms=Alarm count | SIM=SIM Count | ProdID=Product ID


Cachevault_Info :
===============

------------------------------------
Model  State   Temp Mode MfgDate    
------------------------------------
CVPM05 Optimal 22C  -    2021/11/26 
------------------------------------
```

# Текст для README.md / Описания датасета
```markdown
# High-Precision Nontrivial Zeros of the Riemann Zeta Function (t ≈ 10^12)

## Overview
This repository contains a high-density, continuous dataset of nontrivial zeros of the Riemann zeta function computed at ultra-high height ($t \ge 10^{12}$). The data is intended for statistical research in number theory, spectral analysis of the zeta function, and verification of Random Matrix Theory (RMT) models.

## Dataset Specifications
- **Height Interval:** $t \in [10^{12}, 10^{12} + \Delta]$
- **Total Elements:** 254,748,753,874 (and growing)
- **Data Structure:** Flat binary file containing a continuous array of 64-bit Floating-Point numbers (`double`, IEEE 754), ordered chronologically by strict monotonic increase.
- **Element Size:** 8 bytes per zero.

## Methodology & Validation
The dataset was computed using a performance-optimized C pipeline deployed on a 64-core AMD EPYC platform under NixOS. 
- **Core Engine:** Hardy's $Z$-function computed via localized Taylor series expansions and 12-iteration micro-bisection for zero-crossing localization.
- **I/O Subsystem:** Shared-Nothing direct pipeline streaming to a raw SAS SSD RAID-0 array to eliminate filesystem jitter.
- **Validation:** 100% of the stream is audited by an independent `ZetaValidator` routine, confirming **0 duplicates** and **0 monotonicity violations** ($\gamma_{n+1} > \gamma_n$).
```

# Вот лучшие бесплатные платформы, где вы можете надежно хранить и публиковать терабайтные бинарные массивы:
## 1. Zenodo (Рекомендуется для науки)
Это ведущий европейский репозиторий для научных данных, созданный под эгидой CERN (ЦЕРН) и программы OpenAIRE.
- **Лимиты**: Полностью бесплатно до 50 Гб на один датасет. Количество датасетов не ограничено, то есть вы можете выкладывать блоки по отдельности (например, по 10–20 Гб). Если проект разрастется, через официальную поддержку можно бесплатно запросить расширение лимита до нескольких терабайт.
- **Плюсы**: Каждой публикации автоматически присваивается официальный цифровой идентификатор DOI (Digital Object Identifier). Любой математик в мире, который будет использовать ваши триллионные нули для анализа, сможет официально цитировать вашу работу в научных статьях.Срок хранения: Пожизненное (гарантировано инфраструктурой ЦЕРН на десятилетия вперед).

## 2. Harvard Dataverse
Открытый исследовательский репозиторий, поддерживаемый Гарвардским университетом.
- **Лимиты**: Бесплатно до 1 Тб на весь проект (с лимитом до 2.5 Гб на один файл, поэтому бинарные хвосты придется нарезать при выгрузке).
- **Плюсы**: Идеальная индексация в академических поисковиках (Google Scholar, ИНИОН и др.), строгий контроль версий данных и также выдача DOI.

## 3. Hugging Face Datasets
Изначально платформа создавалась для ИИ, но сейчас она превратилась в крупнейший бесплатный хаб для любых Big Data датасетов.
- **Лимиты**: Лимиты на объем репозитория фактически отсутствуют (можно хранить сотни гигабайт и терабайты абсолютно бесплатно).
-**Плюсы**: Данные загружаются через обычный git или git-lfs (Large File Storage), что невероятно удобно автоматизировать прямо из вашей NixOS через скрипты.

## 4. Kaggle Datasets
Платформа для анализа данных и соревнований от Google.
- **Лимиты**: Бесплатно до 100 Гб на один датасет (суммарный объем профиля может быть гораздо больше).
- **Плюсы**: Встроенная мощная облачная Jupyter-среда. Другие математики смогут анализировать ваши нули (строить графики распределений, проверять статистику) прямо в браузере, не скачивая гигабайты к себе на ПК.