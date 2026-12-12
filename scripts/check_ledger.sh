#!/usr/bin/env bash
exit 1

# Global failure counter shared across all 5 check phases
failures=0

# Phase 1: Check required project directories and expected output file
check_structure() {
    local required_dirs=("batches" "scripts" "tests/sample_batches")
    local di
    local phase_failed=0

    for dir in "${required_dirs[@]}"; do
        if [[ ! -d "$dir" ]]; then
            echo "[FAIL] Missing required directory: $dir" >&2
            failures=$((failures + 1))
            phase_failed=1
        fi
    done

    if [[ ! -f "tests/expected_output.txt" ]]; then
        echo "[FAIL] Missing required file: tests/expected_output.txt" >&2
        failures=$((failures + 1))
        phase_failed=1
    fi

    if (( phase_failed == 0 )); then
        echo "[PASS] Phase 1 - Structure check passed."
    fi
}

# Phase 2: Check shebang, execute permission, and Bash syntax for all scripts
check_scripts() {
    local script
    local first_line
    local phase_failed=0

    shopt -s nullglob
    local script_files=(scripts/*.sh)
    shopt -u nullglob

    if (( ${#script_files[@]} == 0 )); then
        echo "[FAIL] No .sh scripts found in scripts/." >&2
        failures=$((failures + 1))
        return
    fi

    for script in "${script_files[@]}"; do
        IFS= read -r first_line < "$script"
        first_line="${first_line%$'\r'}"

        if [[ "$first_line" != "#!/usr/bin/env bash" && "$first_line" != "#!/bin/bash" ]]; then
            echo "[FAIL] Invalid or missing shebang in $script" >&2
            failures=$((failures + 1))
            phase_failed=1
        fi

        if [[ ! -x "$script" ]]; then
            echo "[FAIL] Script is not executable: $script" >&2
            failures=$((failures + 1))
            phase_failed=1
        fi

        if ! bash -n "$script"; then
            echo "[FAIL] Syntax error in $script" >&2
            failures=$((failures + 1))
            phase_failed=1
        fi
    done

    if (( phase_failed == 0 )); then
        echo "[PASS] Phase 2 - Script hygiene and syntax check passed."
    fi
}

# Phase 3: Scan batches/ and scripts/ for hardcoded sensitive secrets
check_secrets() {
    local secret_matches

    secret_matches=$(grep -rnE --exclude="check_ledger.sh" "(CARD_NUMBER=|CVV=|SECRET_KEY=)" batches/ scripts/ || true)

    if [[ -n "$secret_matches" ]]; then
        echo "[FAIL] Sensitive secret pattern detected:" >&2
        echo "$secret_matches" >&2
        failures=$((failures + 1))
    else
        echo "[PASS] Phase 3 - Secret scan passed."
    fi
}

# Phase 4: Validate schema and values of all CSV files in batches/
check_batches() {
    local filepath
    local line_num
    local tx_id category status amount extra
    local phase_failed=0

    shopt -s nullglob
    local batch_files=(batches/*.csv)
    shopt -u nullglob

    if (( ${#batch_files[@]} == 0 )); then
        echo "[FAIL] No CSV files found in batches/." >&2
        failures=$((failures + 1))
        return
    fi

    for filepath in "${batch_files[@]}"; do
        if [[ ! -s "$filepath" ]]; then
            echo "[FAIL] Batch file is empty: $filepath" >&2
            failures=$((failures + 1))
            phase_failed=1
            continue
        fi

        line_num=0
        while IFS=, read -r tx_id category status amount extra; do
            line_num=$((line_num + 1))
            amount="${amount%$'\r'}"
            extra="${extra%$'\r'}"

            # Verify exactly 4 non-empty columns and no extra 5th column
            if [[ -z "$tx_id" || -z "$category" || -n "$extra" ]]; then
                echo "[FAIL] $filepath line $line_num: Invalid column count or empty TX_ID/CATEGORY." >&2
                failures=$((failures + 1))
                phase_failed=1
            fi

            # Verify STATUS is one of APPROVED, DECLINED, or FLAGGED
            if [[ ! "$status" =~ ^(APPROVED|DECLINED|FLAGGED)$ ]]; then
                echo "[FAIL] $filepath line $line_num: Invalid STATUS '$status'." >&2
                failures=$((failures + 1))
                phase_failed=1
            fi

            # Verify AMOUNT is a positive intege
            if [[ ! "$amount" =~ ^[0-9]+$ ]] || (( amount <= 0 )); then
                echo "[FAIL] $filepath line $line_num: AMOUNT '$amount' must be a positive integer." >&2
                failures=$((failures + 1))
                phase_failed=1
            fi
        done < "$filepath"
    done

    if (( phase_failed == 0 )); then
        echo "[PASS] Phase 4 - CSV schema validation passed."
    fi
}

# Phase 5: Compare generated report on sample_batches against expected output
check_functional_test() {
    local diff_output

    if diff_output=$(diff -u <(./scripts/generate_ledger.sh tests/sample_batches) tests/expected_output.txt); then
        echo "[PASS] Phase 5 - Automated functional test (diff -u) passed."
    else
        echo "[FAIL] Phase 5 - Functional test output does not match expected_output.txt:" >&2
        echo "$diff_output" >&2
        failures=$((failures + 1))
    fi
}

# Run all 5 CI Quality Gate phases
check_structure
check_scripts
check_secrets
check_batches
check_functional_test

# Print final result and return appropriate exit code
if (( failures == 0 )); then
    echo "RESULT: ALL CHECKS PASSED!"
    exit 0
else
    echo "RESULT: $failures CHECK(S) FAILED!" >&2
    exit 1
fi
