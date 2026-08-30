# Shared xcodebuild flags. Source from repo scripts; do not invoke xcodebuild here.
# Ad-hoc CI signing only. Local Developer ID/notarization is scripts/package-signed-release.sh.
# Callers must wrap the whole build/test/package command with:
#   /usr/bin/lockf -k /tmp/usageink-build-test.lock <command>
USAGEINK_XCODE_JOBS="${USAGEINK_XCODE_JOBS:-3}"
USAGEINK_XCODE_FLAGS="-jobs ${USAGEINK_XCODE_JOBS} -parallel-testing-enabled NO"
USAGEINK_SIGNING_FLAGS="CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES DEVELOPMENT_TEAM= COMPILER_INDEX_STORE_ENABLE=NO ENABLE_HARDENED_RUNTIME=NO"
USAGEINK_FIXTURE_VERSION="${USAGEINK_FIXTURE_VERSION:-v1}"
