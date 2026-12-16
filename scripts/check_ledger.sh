#!/usr/bin/env bash
# scripts/check_ledger.sh
# 5-phase CI quality gate for the payment ledger repository.
# Run from the repository root:  ./scripts/check_ledger.sh
# Exit 0 = all checks passed, exit 1 = at least one check failed.

failures=0

# ---------------------------------------------------------------- Phase 1
check_structure() {
  local dir
  for dir in batches scripts tests/sample_batches; do
    if [[ -d "$dir" ]]; then
      echo "[PASS] Phase 1: directory '$dir' exists."
    else
      echo "[FAIL] Phase 1: required directory '$dir' is missing."
      failures=$(( failures + 1 ))
    fi
  done

  if [[ -f tests/expected_output.txt ]]; then
    echo "[PASS] Phase 1: file 'tests/expected_output.txt' exists."
  else
    echo "[FAIL] Phase 1: required file 'tests/expected_output.txt' is missing."
    failures=$(( failures + 1 ))
  fi
}

# ---------------------------------------------------------------- Phase 2
check_scripts() {
  local script first_line
  local found=0

  for script in scripts/*.sh; do
    [[ -e "$script" ]] || continue
    found=1

    first_line=$(head -n 1 "$script")
    if [[ "$first_line" == "#!/usr/bin/env bash" || "$first_line" == "#!/bin/bash" ]]; then
      echo "[PASS] Phase 2: '$script' has a valid bash shebang."
    else
      echo "[FAIL] Phase 2: '$script' does not start with #!/usr/bin/env bash or #!/bin/bash."
      failures=$(( failures + 1 ))
    fi

    if [[ -x "$script" ]]; then
      echo "[PASS] Phase 2: '$script' is executable."
    else
      echo "[FAIL] Phase 2: '$script' is not executable (chmod +x it)."
      failures=$(( failures + 1 ))
    fi

    if bash -n "$script" 2>/dev/null; then
      echo "[PASS] Phase 2: '$script' passes bash -n syntax check."
    else
      echo "[FAIL] Phase 2: '$script' has a bash syntax error."
      failures=$(( failures + 1 ))
    fi
  done

  if (( found == 0 )); then
    echo "[FAIL] Phase 2: no scripts found in scripts/."
    failures=$(( failures + 1 ))
  fi
}

# ---------------------------------------------------------------- Phase 3
check_secrets() {
  local hits
  hits=$(grep -rnE --exclude="check_ledger.sh" 'CARD_NUMBER=|CVV=|SECRET_KEY=' batches/ scripts/ 2>/dev/null)

  if [[ -n "$hits" ]]; then
    echo "[FAIL] Phase 3: possible leaked secret(s) found:"
    echo "$hits"
    failures=$(( failures + 1 ))
  else
    echo "[PASS] Phase 3: no leaked secrets detected in batches/ or scripts/."
  fi
}

# ---------------------------------------------------------------- Phase 4
check_batches() {
  local file tx_id category status amount extra
  local found=0
  local line_no

  for file in batches/*.csv; do
    [[ -e "$file" ]] || continue
    found=1
    local file_failures=$failures

    if [[ ! -s "$file" ]]; then
      echo "[FAIL] Phase 4: '$file' is empty."
      failures=$(( failures + 1 ))
      continue
    fi

    line_no=0
    while IFS=, read -r tx_id category status amount extra || [[ -n "$tx_id" ]]; do
      line_no=$(( line_no + 1 ))
      amount="${amount%$'\r'}"
      extra="${extra%$'\r'}"
      [[ -z "$tx_id" && -z "$category" && -z "$status" && -z "$amount" ]] && continue

      if [[ -z "$tx_id" || -z "$category" || -n "$extra" ]]; then
        echo "[FAIL] Phase 4: '$file' line $line_no: expected exactly 4 columns (TX_ID,CATEGORY,STATUS,AMOUNT)."
        failures=$(( failures + 1 ))
        continue
      fi

      if [[ ! "$status" =~ ^(APPROVED|DECLINED|FLAGGED)$ ]]; then
        echo "[FAIL] Phase 4: '$file' line $line_no: invalid STATUS '$status'."
        failures=$(( failures + 1 ))
      fi

      if [[ ! "$amount" =~ ^[0-9]+$ ]]; then
        echo "[FAIL] Phase 4: '$file' line $line_no: AMOUNT '$amount' is not a positive integer."
        failures=$(( failures + 1 ))
      fi
    done < "$file"

    if (( failures == file_failures )); then
      echo "[PASS] Phase 4: '$file' has $line_no valid row(s)."
    fi
  done

  if (( found == 0 )); then
    echo "[FAIL] Phase 4: no batch CSV files found in batches/."
    failures=$(( failures + 1 ))
  fi
}

# ---------------------------------------------------------------- Phase 5
check_functional_test() {
  local diff_output

  if [[ ! -x scripts/generate_ledger.sh ]]; then
    echo "[FAIL] Phase 5: scripts/generate_ledger.sh is missing or not executable."
    failures=$(( failures + 1 ))
    return
  fi

  if diff_output=$(diff -u <(./scripts/generate_ledger.sh tests/sample_batches) tests/expected_output.txt); then
    echo "[PASS] Phase 5: generated report matches tests/expected_output.txt."
  else
    echo "[FAIL] Phase 5: generated report differs from tests/expected_output.txt:"
    echo "$diff_output"
    failures=$(( failures + 1 ))
  fi
}

# ---------------------------------------------------------------- main
echo "=== Payment Ledger CI Quality Gate ==="
check_structure
check_scripts
check_secrets
check_batches
check_functional_test
echo "======================================"

if (( failures == 0 )); then
  echo "RESULT: ALL CHECKS PASSED!"
  exit 0
else
  echo "RESULT: $failures CHECK(S) FAILED!" >&2
  exit 1
fi
