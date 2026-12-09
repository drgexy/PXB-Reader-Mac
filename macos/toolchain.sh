# Keep an explicitly selected toolchain. When only Command Line Tools is selected,
# prefer a complete installed Xcode so its Swift compiler and macOS SDK match.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == */CommandLineTools ]]; then
    for bundle in /Applications/Xcode.app /Applications/Xcode-beta.app; do
        if [[ -d "$bundle/Contents/Developer/Toolchains" ]]; then
            export DEVELOPER_DIR="$bundle/Contents/Developer"
            break
        fi
    done
fi
