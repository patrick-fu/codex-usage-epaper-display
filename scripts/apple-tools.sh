# shellcheck shell=sh
# Overridable Apple packaging tools. Source from repo scripts; do not invoke
# keychain identity lookup here. Callers pass identity/team/profile explicitly.
usageink_codesign() {
  "${USAGEINK_CODESIGN:-codesign}" "$@"
}

usageink_notarytool() {
  if [ -n "${USAGEINK_NOTARYTOOL:-}" ]; then
    "${USAGEINK_NOTARYTOOL}" "$@"
  elif command -v notarytool >/dev/null 2>&1; then
    notarytool "$@"
  else
    xcrun notarytool "$@"
  fi
}

usageink_stapler() {
  if [ -n "${USAGEINK_STAPLER:-}" ]; then
    "${USAGEINK_STAPLER}" "$@"
  elif command -v stapler >/dev/null 2>&1; then
    stapler "$@"
  else
    xcrun stapler "$@"
  fi
}

usageink_spctl() {
  "${USAGEINK_SPCTL:-spctl}" "$@"
}

usageink_xcodebuild() {
  "${USAGEINK_XCODEBUILD:-xcodebuild}" "$@"
}
