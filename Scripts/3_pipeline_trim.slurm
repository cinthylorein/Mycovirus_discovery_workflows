#!/usr/bin/env bash
#SBATCH -J TRIM
#SBATCH --cpus-per-task=2
#SBATCH --mem=4G
#SBATCH --time=10:00:00

set -euo pipefail
set -x

: "${CONFIG:?Need CONFIG exported (path to pipeline.env)}"
source "$CONFIG"

: "${RAW_DIR:?Need RAW_DIR}"
: "${TRIMMOMATIC_JAR:?Need TRIMMOMATIC_JAR (path to Trimmomatic .jar)}"
: "${CLIP:?Need CLIP (adapter fasta for ILLUMINACLIP)}"
: "${TRIM_OUT:?Need TRIM_OUT}"
: "${UNPAIRED:?Need UNPAIRED}"
: "${TRIM_LOG_DIR:?Need TRIM_LOG_DIR}"

THREADS="${SLURM_CPUS_PER_TASK:-2}"
TASK_ID="${SLURM_ARRAY_TASK_ID:-0}"

mkdir -p "$TRIM_OUT" "$UNPAIRED" "$TRIM_LOG_DIR"

JAVA_MIN_MEM="${JAVA_MIN_MEM:-4G}"
JAVA_MAX_MEM="${JAVA_MAX_MEM:-4G}"

shopt -s nullglob

read1_list=(
  "$RAW_DIR"/SRR*_1.fastq
  "$RAW_DIR"/SRR*_1.fastq.gz
  "$RAW_DIR"/SRR*_1.fq.gz
)

if (( ${#read1_list[@]} == 0 )); then
  echo "ERROR: No SRR*_1.fastq, SRR*_1.fastq.gz, or SRR*_1.fq.gz files found in $RAW_DIR" >&2
  exit 1
fi

read1="${read1_list[$TASK_ID]:-}"
if [[ -z "$read1" ]]; then
  echo "ERROR: No read1 for task $TASK_ID (n=${#read1_list[@]})" >&2
  exit 1
fi

if [[ "$read1" == *.fastq.gz ]]; then
  prefix="$(basename "${read1%_1.fastq.gz}")"
  read2="$RAW_DIR/${prefix}_2.fastq.gz"
  ext="fastq.gz"
elif [[ "$read1" == *.fq.gz ]]; then
  prefix="$(basename "${read1%_1.fq.gz}")"
  read2="$RAW_DIR/${prefix}_2.fq.gz"
  ext="fq.gz"
elif [[ "$read1" == *.fastq ]]; then
  prefix="$(basename "${read1%_1.fastq}")"
  read2="$RAW_DIR/${prefix}_2.fastq"
  ext="fastq"
else
  echo "ERROR: Unsupported read1 filename: $read1" >&2
  exit 1
fi

if [[ ! -f "$read2" ]]; then
  echo "ERROR: Missing mate for $prefix. Expected: $read2" >&2
  exit 1
fi

OUT_PAIRED_1="${TRIM_OUT}/${prefix}_trimmomatic_R1.${ext}"
OUT_UNPAIRED_1="${UNPAIRED}/${prefix}_trimmomatic_unpaired_1.${ext}"
OUT_PAIRED_2="${TRIM_OUT}/${prefix}_trimmomatic_R2.${ext}"
OUT_UNPAIRED_2="${UNPAIRED}/${prefix}_trimmomatic_unpaired_2.${ext}"

sample_log="${TRIM_LOG_DIR}/${prefix}.trimmomatic.log"

echo "Trimming sample=${prefix}"
echo "task_id=$TASK_ID"
echo "read1=$read1"
echo "read2=$read2"
echo "threads=$THREADS"
echo "out_paired_1=$OUT_PAIRED_1"
echo "out_unpaired_1=$OUT_UNPAIRED_1"
echo "out_paired_2=$OUT_PAIRED_2"
echo "out_unpaired_2=$OUT_UNPAIRED_2"
echo "log=$sample_log"

java -Xms"${JAVA_MIN_MEM}" -Xmx"${JAVA_MAX_MEM}" -jar "$TRIMMOMATIC_JAR" PE \
  -threads "$THREADS" \
  "$read1" "$read2" \
  "$OUT_PAIRED_1" "$OUT_UNPAIRED_1" "$OUT_PAIRED_2" "$OUT_UNPAIRED_2" \
# 1. Remove Illumina adapter sequences using the reference FASTA file stored in $CLIP
#    - 2  (seedMismatches): allows up to 2 mismatches when matching the initial adapter seed.
#    - 30 (palindromeClipThreshold): alignment score threshold for detecting adapter read-through in overlapping paired-end reads.
#    - 10 (simpleClipThreshold): minimum alignment score (~17 bp match) to clip adapters in single reads.
  ILLUMINACLIP:"$CLIP":2:30:10 \

# 2. Trim low-quality regions using a 5-base sliding window from the 5' to 3' end
#    - 5  (windowSize): scans across 5 consecutive bases at a time.
#    - 20 (requiredQuality): clips the rest of the read as soon as the average Phred score within the window drops below Q20.
  SLIDINGWINDOW:5:20 \

# 3. Discard short residual reads left over after adapter and quality trimming
#    - 50 (length): drops any read whose final length is shorter than 50 bp to avoid ambiguous short fragments during assembly.
  MINLEN:50 \
  SLIDINGWINDOW:5:20 \
  MINLEN:50 \
  > "$sample_log" 2>&1

echo "Done sample=${prefix}"
