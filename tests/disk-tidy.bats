#!/usr/bin/env bats

# Tests for scripts/disk-tidy.sh. Nothing here deletes data: the threshold
# and dry-run paths stop before any cleanup step runs.

SCRIPT="$BATS_TEST_DIRNAME/../scripts/disk-tidy.sh"

setup() {
  TEST_DIR="$(mktemp -d)"
  export DISK_TIDY_LOG="$TEST_DIR/disk-tidy.log"
}

teardown() {
  rm -rf "$TEST_DIR"
}

@test "prunable_tools strips versions, dedupes and leaves python out" {
  source "$SCRIPT"
  input='mise node@22.21.1 is prunable: no tracked config
mise node@24.11.0 is prunable: node is required at 24
mise npm:@scope/cli@1.2.3 is prunable: no tracked config
mise python@3.13.12 is prunable: python is required at 3.13.14
mise node@22.21.1 [dryrun]  uninstall'
  run prunable_tools <<<"$input"
  [ "$status" -eq 0 ]
  [ "$output" = $'node\nnpm:@scope/cli' ]
}

@test "skips when free space is above the threshold" {
  DISK_TIDY_MIN_FREE_GB=0 run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"skip"* ]]
}

@test "dry-run lists steps and changes nothing" {
  DISK_TIDY_MIN_FREE_GB=100000 run bash "$SCRIPT" --dry-run
  [ "$status" -eq 0 ]
  # Which steps are listed depends on the tools installed, so check only that none ran.
  [[ "$output" == *"start"* ]]
  [[ "$output" != *"ok   "* ]]
  [[ "$output" != *"FAILED"* ]]
  [[ "$output" != *"done"* ]]
}

@test "rejects a threshold that is not a whole number" {
  DISK_TIDY_MIN_FREE_GB=50G run bash "$SCRIPT" --dry-run
  [ "$status" -eq 2 ]
  [[ "$output" == *"whole number"* ]]
}

@test "rejects unknown arguments" {
  run bash "$SCRIPT" --nope
  [ "$status" -eq 2 ]
}
