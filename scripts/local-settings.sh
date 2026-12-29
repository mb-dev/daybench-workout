# Sourced by the scripts: `setting NAME` prints the value from the environment
# or the settings files (see local.xcconfig.example), and fails without one.
setting() {
  local name="$1" value
  value="$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); from local_settings import require; print(require(sys.argv[2]))' \
    "$LOCAL_SETTINGS_DIR" "$name")" || return 1
  printf '%s\n' "$value"
}
