#!/bin/bash
# Full test-split evaluation: bash research/eval/run_test.sh <eval_dir>   (eval_dir prepared by prepare_asap.py)
set -euo pipefail
cd "$(dirname "$0")"
E=$(cd "${1:?eval dir}" && pwd); B=$(cd ../../AgogikCore && pwd)/.build/release/agogik
SPLIT=test JOBS=2 python3 -I evaluate.py "$E" "$B" test_full > logs_test_full.txt 2>&1
SPLIT=test JOBS=2 python3 -I evaluate.py "$E" "$B" test_norefine --no-refine > logs_test_norefine.txt 2>&1
SPLIT=test JOBS=2 python3 -I evaluate.py "$E" "$B" test_nopitch --pitch-weight 0 > logs_test_nopitch.txt 2>&1
SPLIT=test JOBS=2 python3 -I evaluate.py "$E" "$B" test_chroma --no-refine --pitch-weight 0 --onset-weight 0 > logs_test_chroma.txt 2>&1
python3 -I degrade.py "$E" > degrade.log 2>&1
SPLIT=test JOBS=2 AUDIO=audio_phone.wav python3 -I evaluate.py "$E" "$B" test_phone > logs_test_phone.txt 2>&1
python3 -I mismatch.py "$E" "$B" > logs_mismatch.txt 2>&1
python3 -I report.py "$E"
