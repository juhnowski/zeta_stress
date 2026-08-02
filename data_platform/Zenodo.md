# Письмо на увеличение лимитов
```
Dear Zenodo Support Team,

I am writing to kindly request a storage quota extension of 2 TB for an upcoming scientific dataset within the field of computational number theory and quantum chaos.

Dataset Title: High-Precision Nontrivial Zeros of the Riemann Zeta Function at Ultra-High Height (t ≈ 10^12)
Primary Researcher: Ilya (Independent Researcher)

Project Context and Scientific Value:
This project, "Zeta-Stress," focuses on the massive calculation of nontrivial zeros of the Riemann zeta function (via Hardy's Z-function) at ultra-high altitudes (t >= 1,000,000,000,000). The data is generated on a dedicated 64-core AMD EPYC (Zen 2 Architecture) node running NixOS. 

To bypass memory and formatting overheads, the math core relies on local Taylor expansion and precise bisection algorithms implemented via specialized C/AVX2 vector routines. The coordinates of the zeros are streamed directly to a high-speed raw RAID-0 block device, ensuring no structural gaps. All outputs are strictly verified for strict monotonicity and absolute uniqueness using a custom validation framework.

Current Progress & Data Specs:
- Total computed zeros to date: 254,748,753,874 (254+ Billion zeros)
- Data format: Monolithic uncompressed binary arrays of 8-byte IEEE 754 Double-precision floats.
- Current volume on disk: ~1.9 TB (out of 8.1 TB total allocated on-premise storage).
- Compressibility: The dataset can be packaged using Zstandard (zstd) to optimize network bandwidth and repository efficiency.

This dataset will be invaluable for researchers investigating the Riemann Hypothesis, local spacing distributions, Montgomery's pair correlation conjecture, and Random Matrix Theory (RMT) statistical testing. 

Due to the monolithic nature of the calculated intervals, splitting the data into standard 50 GB blocks would break the continuous time-series continuity, which is critical for offline spectral analysis. Therefore, we are requesting a dedicated 2 TB quota to publish this dataset as an open-access scientific resource.

Thank you very much for your time, support, and for maintaining Zenodo as a cornerstone of open science.

Sincerely,
Ilya
Project Lead, "Zeta-Stress" Pipeline
```

# Описание для датасета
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
# Что написать в пояснении к данным (для Zenodo / коллег-математиков):
```bash
DESCRIPTION OF THE DATASET:
- Scope: High-density continuous computation of the nontrivial zeros of the Riemann Zeta Function.
- Height Interval (t): From 1,000,000,000,000.0 to 1,062,059,673,529.0
- Total Number of Zeros: 254,748,753,874 (Strictly verified)
- File Format: Monolithic binary chunks split into 50 GB blocks, compressed with Zstandard (zstd --fast=3). 
- Precision: 8-byte IEEE 754 Double precision floats per zero coordinate.
- Mathematical Verification: Verified via custom automated validation framework (ZetaValidator). The dataset exhibits 0 duplicates and 0 monotonicity violations (gamma_{n+1} > gamma_n), making it perfect for Local Spacing Distribution analysis and verification of Random Matrix Theory (RMT) conjectures.
```