#!/bin/bash
set -eo pipefail

# Global configurations
export TIME="$(date "+%Y%m%d%H%M")"
export total_build_start=$(date +"%s")

export TARGET_DEVICE=$(echo "munch" | tr '[:upper:]' '[:lower:]')

export KERNEL_NAME="Perf"

# Options:
# - Single ROM: ROM_TYPES=("aosp")
# - Multiple ROMs: ROM_TYPES=("aosp" "miui")
# - All ROMs: ROM_TYPES=() # Leave empty array for all ROM types - aosp, miui, oplus supported
export ROM_TYPES=("aosp")

# Define branches and ROMs as arrays
# Options:
# - Single branch: KERNEL_BRANCHES=("wip-next")
# - Multiple branches: KERNEL_BRANCHES=("wip-next" "main" "dev")
# - All branches: KERNEL_BRANCHES=() # Leave empty array for all branches in Kernel Source
export KERNEL_BRANCHES=("android15-lineage22-mod")

export KERNEL_SOURCE_URL="https://github.com/UdayKumarChunduru/kernel_xiaomi_sm8250_mod"
export SANITIZED_KERNEL_URL=$(echo "$KERNEL_SOURCE_URL" | sed 's|\.git$||' | sed 's|/$||')
export KERNEL_REPO_PATH=$(echo "$SANITIZED_KERNEL_URL" | sed 's|https://github.com/||')
export KERNEL_REPO_OWNER=$(echo "$KERNEL_REPO_PATH" | cut -d'/' -f1)
export KERNEL_REPO_NAME=$(echo "$KERNEL_REPO_PATH" | cut -d'/' -f2)

export CLANG="aosp 21"

export KPM=false
export KPM_PART=$([[ "$KPM" == "true" ]] && echo "kpm" || true)

export KERNEL_TYPE=$(echo "Unofficial" | tr '[:upper:]' '[:lower:]')

export RELEASE_TAG="v18.0-Artful"

# Telegram Configuration
export TG_BOT_TOKEN="BOT_TOKEN from @Botfather"
export TG_CHAT_ID="chatid(group,chat,channel)"
export TG_TOPIC_ID="thread id of group if in case of any topic"            # Optional: set if you want to deploy your file to a specific telegram group topic

# Path Configuration
DIR="$PWD"
KERNEL_BASE_DIR="$DIR/Kernels"
CLANG_BASE_DIR="$DIR/Clang"

open_terminal_with_command() {
    local cmd="$1"

    # Try common terminals by command existence
    if command -v konsole &>/dev/null; then
        konsole --new-tab -e bash -c "$cmd; exec bash" &
    elif command -v gnome-terminal &>/dev/null; then
        gnome-terminal -- bash -c "$cmd; exec bash" &
    elif command -v xfce4-terminal &>/dev/null; then
        xfce4-terminal --tab -e "bash -c '$cmd; exec bash'" &
    elif command -v mate-terminal &>/dev/null; then
        mate-terminal -- bash -c "$cmd; exec bash" &
    elif command -v tilix &>/dev/null; then
        tilix -e bash -c "$cmd; exec bash" &
    elif command -v xterm &>/dev/null; then
        xterm -e "$cmd; exec bash" &
    elif command -v urxvt &>/dev/null; then
        urxvt -e bash -c "$cmd; exec bash" &
    else
        echo "No supported terminal emulator found, running in current shell"
    fi
}

# Check and install required packages
check_packages() {
    local required_packages=(
        jq bc python3 software-properties-common build-essential libelf-dev
        libssl-dev libncurses-dev libhiredis1.1.0 flex bison curl wget git
        p7zip-full tar gzip zstd gcc-aarch64-linux-gnu gcc-arm-linux-gnueabi
    )

    echo "📦 Checking required apt packages..."

    local missing_packages=()
    for pkg in "${required_packages[@]}"; do
        if ! dpkg -s "$pkg" &>/dev/null; then
            missing_packages+=("$pkg")
        fi
    done

    if [ ${#missing_packages[@]} -eq 0 ]; then
        echo "All required packages are already installed."
    else
        echo "Missing packages detected: ${missing_packages[*]}"
        echo "Installing missing packages..."
        sudo apt-get update
        sudo apt-get install -y "${missing_packages[@]}"
        echo "Installation complete."
    fi
}

# Generate build matrix
generate_matrix() {
    local roms=()
    local branches=()

    # Handle ROM types
    if [ ${#ROM_TYPES[@]} -eq 0 ]; then
        roms=("aosp" "miui" "oplus")
        echo "Using all ROM types: ${roms[*]}"
    else
        roms=("${ROM_TYPES[@]}")
        echo "Using specified ROM types: ${roms[*]}"
    fi

    # Handle kernel branches
    if [ ${#KERNEL_BRANCHES[@]} -eq 0 ]; then
        echo "Fetching all branches from kernel source..."
        mapfile -t branches < <(git ls-remote --heads "$KERNEL_SOURCE_URL" | awk -F'/' '{print $NF}')
        echo "Found branches: ${branches[*]}"
    else
        branches=("${KERNEL_BRANCHES[@]}")
        echo "Using specified branches: ${branches[*]}"
    fi

    # Export arrays for global use
    export ROMS=("${roms[@]}")
    export BRANCHES=("${branches[@]}")
    export TOTAL_BUILDS=$(( ${#ROMS[@]} * ${#BRANCHES[@]} ))

    echo "=============================================="
    echo "Total builds to run: $TOTAL_BUILDS"
    echo "ROMs: ${ROMS[*]}"
    echo "Branches: ${BRANCHES[*]}"
    echo "=============================================="
}

# Clone Kernel Source for each branch
clone_kernel_sources() {
    mkdir -p "$KERNEL_BASE_DIR"

    for branch in "${BRANCHES[@]}"; do
        echo "=============================================="
        echo "Cloning kernel source for branch: $branch"
        echo "=============================================="

        export SANITIZED_BRANCH=$(echo "$branch" | sed 's/[^a-zA-Z0-9_]/_/g')
        export kernel_dir="$KERNEL_BASE_DIR/$SANITIZED_BRANCH"

        declare -g SANITIZED_BRANCH kernel_dir

        rm -rf "$kernel_dir"
        git clone --depth 1 --branch "$branch" "$KERNEL_SOURCE_URL" "$kernel_dir"

        cd "$kernel_dir"

        [[ -d "anykernel" ]] && echo "Removing existing anykernel..." && rm -rf anykernel
        echo "Cloning anykernel from remote..." && git clone "https://github.com/UdayKumarChunduru/anykernel.git" "$kernel_dir/anykernel" || exit 1

        # Setup SU Manager
        echo "Setting up kernel manager"
        for f in managerpatch.sh nextpatch.sh ksupatch.sh; do [ -f "$f" ] && mv "$f" setup_sumanager.sh || :; done
        [ -f setup_sumanager.sh ] && bash setup_sumanager.sh || :
        echo "Kernel manager setup completed for branch: $branch"

        cd "$DIR"
    done
}

# Setup Clang
setup_clang() {
    local clang_url
    case "$CLANG" in
        "aosp 21")
            clang_url="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/508ea7dd0d8f681904d0422e98af9613aaabf180/clang-r574158.tar.gz"
            ;;
        "aosp 20")
            clang_url="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r547379.tar.gz"
            ;;
        "WeebX Stable 20.0.0git")
            clang_url="https://github.com/XSans0/WeebX-Clang/releases/download/WeebX-Clang-20.0.0git-release/WeebX-Clang-20.0.0git.tar.gz"
            ;;
        "WeebX Stable 19.1.5")
            clang_url="https://github.com/XSans0/WeebX-Clang/releases/download/WeebX-Clang-19.1.5-release/WeebX-Clang-19.1.5.tar.gz"
            ;;
        "ZyC Stable 22.0.0git")
            clang_url="https://github.com/ZyCromerZ/Clang/releases/download/22.0.0git-20250928-release/Clang-22.0.0git-20250928.tar.gz"
            ;;
        "Neutron 19.0.0git")
            clang_url="https://github.com/Neutron-Toolchains/clang-build-catalogue/releases/download/10032024/neutron-clang-10032024.tar.zst"
            ;;
        *)
            echo "⚠️ Unknown Clang option! Falling back to aosp 20"
            clang_url="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r547379.tar.gz"
            ;;
    esac

    # Check if clang directory exists and is not empty
    if [[ ! -d "$CLANG_BASE_DIR" || -z "$(ls -A "$CLANG_BASE_DIR" 2>/dev/null)" ]]; then
        mkdir -p "$CLANG_BASE_DIR" && cd "$CLANG_BASE_DIR"

        local c_out="clang.tar.${clang_url##*.}"
        echo "Downloading Clang: $CLANG"
        wget -O "$c_out" -q --show-progress --progress=bar:force:noscroll --retry-connrefused "$clang_url"

        # Extract based on archive type
        if [[ $c_out == *.gz ]]; then
            tar -xvzf "$c_out"
        elif [[ $c_out == *.zst ]]; then
            unzstd -d "$c_out"
            tar -xvf clang.tar
            rm -rf clang.tar
        else
            echo "Unsupported archive type: $clang_url"
            exit 1
        fi

        rm -rf "$c_out"
        echo "Clang setup complete!"
        cd "$DIR"
    else
        echo "Clang directory exists and is not empty, skipping download."
    fi
}

# Build function
build_kernel() {
    export ROM_TYPE=$1
    export KERNEL_BRANCH="$2"
    export BRANCH_PART=$(echo "$KERNEL_BRANCH" | grep -oi 'susfs' || true | tr '[:upper:]' '[:lower:]')

    # Set Kernel file Zipname
    export ZIP_NAME="${KERNEL_NAME}${BRANCH_PART:+-$BRANCH_PART}${KPM_PART:+-$KPM_PART}-${TARGET_DEVICE}-${ROM_TYPE}-${KERNEL_TYPE}-${RELEASE_TAG}-${TIME}.zip"
    declare -g ZIP_NAME

    echo "================================================================================="
    echo "Building for TARGET DEVICE: $TARGET_DEVICE, ROM_TYPE=${ROM_TYPE^^}, KERNEL_BRANCH=$KERNEL_BRANCH, ZIP_NAME=$ZIP_NAME"
    echo "================================================================================="

    cd "$kernel_dir"

    if [[ -z "$ROM_TYPE" || ( "$ROM_TYPE" != "aosp" && "$ROM_TYPE" != "miui" && "$ROM_TYPE" != "oplus" ) ]]; then
        echo "Invalid or missing ROM_TYPE: '$ROM_TYPE'."
        echo "Please set ROM_TYPE to one of: aosp, miui, oplus"
        exit 1
    fi

    local compilation_start=$(date +"%s")
    local out_dir="out_$ROM_TYPE"
    local artifact_dir="${out_dir}/artifact"
    local zimage_dir="${out_dir}/arch/arm64/boot"

    local kernel_defconfig="${TARGET_DEVICE}_defconfig"
    local config_dir
    local make_defconfig

    if [[ -f "arch/arm64/configs/$kernel_defconfig" ]]; then
        config_dir="arch/arm64/configs"
        make_defconfig="$kernel_defconfig"
        echo "Using defconfig from: $config_dir/$kernel_defconfig"
    elif [[ -f "arch/arm64/configs/vendor/$kernel_defconfig" ]]; then
        config_dir="arch/arm64/configs/vendor"
        make_defconfig="vendor/$kernel_defconfig"
        echo "Using defconfig from: $config_dir/$kernel_defconfig"
    else
        echo "Error: $kernel_defconfig not found in standard locations!"
        exit 1
    fi

    # Update CONFIG_LOCALVERSION with kernel name and release tag
    if [[ -n "$RELEASE_TAG" ]]; then
        echo "Updating CONFIG_LOCALVERSION to -${KERNEL_NAME}-${RELEASE_TAG}"
        sed -i -e "s/CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION=\"-${KERNEL_NAME}-${RELEASE_TAG}\"/" "$config_dir/$kernel_defconfig"
    fi

    export PATH="$CLANG_BASE_DIR/bin:$PATH"
    export KBUILD_BUILD_USER="Uday"
    export KBUILD_BUILD_HOST="Linux"
    export KBUILD_BUILD_TIMESTAMP="$(TZ=Asia/Kolkata date)"
    export KBUILD_COMPILER_STRING="$($CLANG_BASE_DIR/bin/clang --version | head -n 1 | perl -pe 's///gs' | sed -e 's/  / /g' -e 's/[[:space:]]$//')"
    export CLANG_VERSION=$(echo "$KBUILD_COMPILER_STRING" | grep -o 'clang version [^(]*([^)]*)')
    export MAKE_ARGS="ARCH=arm64 SUBARCH=arm64 O=$out_dir CC=clang CROSS_COMPILE=aarch64-linux-gnu- CROSS_COMPILE_ARM32=arm-linux-gnueabi- CROSS_COMPILE_COMPAT=arm-linux-gnueabi- CLANG_TRIPLE=aarch64-linux-gnu- LLVM=1 LLVM_IAS=1 AR=llvm-ar NM=llvm-nm OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip LD=ld.lld PYTHON=python3"
    export KCFLAGS="-w"

    echo "Clang: $CLANG_VERSION"
    echo "Cleaning previous build..."
    rm -rf "$out_dir"
    mkdir -p "$out_dir"

    if [[ "$ROM_TYPE" == "miui" || "$ROM_TYPE" == "oplus" ]]; then
        echo "Adjusting panel dimensions for HyperOS or OPLUS..."

        # MIUI-specific panel dimensions patches
        sed -i 's/qcom,mdss-pan-physical-width-dimension = <70>;$/qcom,mdss-pan-physical-width-dimension = <695>;/' arch/arm64/boot/dts/vendor/qcom/dsi-panel-l11r-38-08-0a-dsc-cmd.dtsi
        sed -i 's/qcom,mdss-pan-physical-height-dimension = <155>;$/qcom,mdss-pan-physical-height-dimension = <1546>;/' arch/arm64/boot/dts/vendor/qcom/dsi-panel-l11r-38-08-0a-dsc-cmd.dtsi

        # OPLUS-specific configurations
        if [[ "$ROM_TYPE" == "oplus" ]]; then
            echo "Applying OPLUS specific configurations..."
            grep -q "# CONFIG_OPLUS_PORT is not set" "$config_dir/$kernel_defconfig" && \
            sed -i -e '/# CONFIG_OPLUS_PORT is not set/c\CONFIG_OPLUS_PORT=y' "$config_dir/$kernel_defconfig" || \
            (grep -q "CONFIG_OPLUS_PORT" "$config_dir/$kernel_defconfig" || echo "CONFIG_OPLUS_PORT=y" >> "$config_dir/$kernel_defconfig")

            $kernel_dir/scripts/config --file $out_dir/.config -e CONFIG_OPLUS_PORT
        fi
    fi

    if [[ "$KPM" == "true" ]]; then
        for config in KPM KALLSYMS KALLSYMS_ALL; do
            grep -q "# $config is not set" "$config_dir/$kernel_defconfig" && \
            sed -i -e "/# $config is not set/c\\CONFIG_$config=y" "$config_dir/$kernel_defconfig" || \
            (grep -q "CONFIG_$config" "$config_dir/$kernel_defconfig" || echo "CONFIG_$config=y" >> "$config_dir/$kernel_defconfig")
        done

        $kernel_dir/scripts/config --file $out_dir/.config -e KPM -e KALLSYMS -e KALLSYMS_ALL
    fi

    total_cores=$(nproc --all)
    cores=$(( total_cores / (TOTAL_BUILDS + 1) ))
    echo "$cores"
    if (( cores < 1 )); then
      cores=1
    fi

    # Kernel compilation
    echo "Starting kernel compilation for $ROM_TYPE..."
    make $MAKE_ARGS KCFLAGS="$KCFLAGS" "$make_defconfig"
    make $MAKE_ARGS KCFLAGS="$KCFLAGS" -j$cores

    # List Generated Images
    du -h "$zimage_dir"/* 2>/dev/null | sort -h || echo "No images found in $zimage_dir"
    [[ -f "$zimage_dir/dtb.img" ]] && { mv "$zimage_dir/dtb.img" "$zimage_dir/dtb"; } || find "$zimage_dir/dts" -name '*.dtb' -exec cat {} + > "$zimage_dir/dtb" 2>/dev/null || :

    # KPM patch
    if [[ "$KPM" == "true" ]]; then
        echo "🔧 Patching KPM for $ROM_TYPE..."
        cd "$zimage_dir" || exit 1
        curl -LSs "https://github.com/SukiSU-Ultra/SukiSU_KernelPatch_patch/releases/download/0.12.1/patch_linux" -o patch
        chmod +x patch
        [[ -f "Image.gz" ]] && { rm Image.gz; } || :
        ./patch
        [[ -f "Image" ]] && { rm Image && mv oImage Image; } || :
        cd "$kernel_dir"
    fi

    # Artifact preparation
    echo "📦 Preparing $ROM_TYPE artifacts..."
    mkdir -p "$artifact_dir"
    [[ -f "$zimage_dir/Image" ]] && cp -fp "$zimage_dir/Image" "$artifact_dir" || echo "⚠ Warning: Image not found, skipping..."
    [[ -f "$zimage_dir/dtbo.img" ]] && cp -fp "$zimage_dir/dtbo.img" "$artifact_dir" || echo "⚠ Warning: dtbo.img not found, skipping..."
    [[ -f "$zimage_dir/dtb" ]] && cp -fp "$zimage_dir/dtb" "$artifact_dir" || echo "⚠ Warning: dtb not found, skipping..."
    cp -rp ./anykernel/* "$artifact_dir"

    # Create ZIP
    cd "$artifact_dir" || exit 1
    echo "📦 Creating ZIP: $ZIP_NAME"
    7z a -tzip -mm=Deflate -mx=9 -mfb=258 -mpass=15 -mmt=on -bb3 "$ZIP_NAME" *

    mv $ZIP_NAME $DIR

    local compilation_end=$(date +"%s")
    local compilation_time=$((compilation_end - compilation_start))
    echo "$ROM_TYPE build completed in $((compilation_time / 60)) minute(s) and $((compilation_time % 60)) seconds"

    cd "$DIR"

    # Send to Telegram
    send_to_telegram
}

# Telegram function
send_to_telegram() {
    if [[ -z "$TG_BOT_TOKEN" || -z "$TG_CHAT_ID" ]]; then
        echo "Telegram credentials not set: TG_BOT_TOKEN='$TG_BOT_TOKEN' TG_CHAT_ID='$TG_CHAT_ID'"
        echo "Skipping Telegram message"
        return
    fi

    echo "Fetching total commit count for $KERNEL_REPO_OWNER/$KERNEL_REPO_NAME (branch: ${KERNEL_BRANCH})..."
    local total_commit_count=$(curl -sI "https://api.github.com/repos/$KERNEL_REPO_OWNER/$KERNEL_REPO_NAME/commits?per_page=1&sha=${KERNEL_BRANCH}" | grep -i '^link:' \
        | sed -n 's/.*page=\([0-9]*\)>; rel="last".*/\1/p')
    echo "Total commits: ${total_commit_count}"

    export COMMIT_HASH=$(git ls-remote "$KERNEL_SOURCE_URL" "refs/heads/$KERNEL_BRANCH" | awk '{print $1}' | cut -c1-7)
    local commit_url="[${COMMIT_HASH}](${KERNEL_SOURCE_URL}/commit/${COMMIT_HASH})"

    local caption="$ROM_TYPE \\- \\#test\\_${total_commit_count}

${commit_url}"

    local chat_opts=""
    [ -n "$TG_TOPIC_ID" ] && chat_opts="-F chat_id=$TG_CHAT_ID -F message_thread_id=$TG_TOPIC_ID" || chat_opts="-F chat_id=$TG_CHAT_ID"

    curl -s -X POST "https://api.telegram.org/bot$TG_BOT_TOKEN/sendDocument" \
        $chat_opts \
        -F document=@"$ZIP_NAME" \
        -F caption="$caption" \
        -F parse_mode="MarkdownV2" \
        -F disable_web_page_preview=true
}

# Main execution
main() {
    # Check and install packages
    check_packages

    # Generate build matrix
    generate_matrix

    # Clone kernel sources for all branches
    clone_kernel_sources

    # Setup Clang (once for all builds)
    setup_clang

    # Execute builds in separate Konsole tabs
    for branch in "${BRANCHES[@]}"; do
        for rom in "${ROMS[@]}"; do
            echo "Starting build for ROM: $rom, Branch: $branch"
            build_cmd=$(cat << EOF

export cores='$cores'
export total_build_start='$total_build_start'
export TIME='$TIME'
export DIR='$DIR'
export KERNEL_BASE_DIR='$KERNEL_BASE_DIR'
export kernel_dir='$kernel_dir'
export CLANG_BASE_DIR='$CLANG_BASE_DIR'
export KERNEL_NAME='$KERNEL_NAME'
export KERNEL_SOURCE_URL='$KERNEL_SOURCE_URL'
export TARGET_DEVICE='$TARGET_DEVICE'
export KERNEL_TYPE='$KERNEL_TYPE'
export KPM='$KPM'
export KPM_PART='$KPM_PART'
export RELEASE_TAG='$RELEASE_TAG'
export TG_BOT_TOKEN='$TG_BOT_TOKEN'
export TG_CHAT_ID='$TG_CHAT_ID'
export TG_TOPIC_ID='$TG_TOPIC_ID'
export TOTAL_BUILDS='$TOTAL_BUILDS'

$(declare -f build_kernel send_to_telegram)

if build_kernel '$rom' '$branch' > >(tee -a "${KERNEL_NAME}${TIME}.log") 2>&1; then
    echo 'Build successful. Closing window...'
    exit 0
else
    echo 'Build failed. See log file: ' "\${KERNEL_NAME}${TIME}.log"
    echo 'Press any key to close...'
    read -n1
    exit 1
fi
EOF
)
            open_terminal_with_command "$build_cmd"
        done
    done

    echo "✅ All build jobs started in separate Konsole tabs"
    echo "📊 Total builds: $TOTAL_BUILDS"
    wait

    echo "Kernel Compilation logs saved to $DIR/${KERNEL_NAME}${TIME}.log"
    # Build done
    local total_build_end=$(date +"%s")
    local total_build_time=$(( total_build_end - total_build_start ))
    echo "Total build time is $((total_build_time / 60)) minute(s) and $((total_build_time % 60)) seconds"
}

# Run main function
main "$@"
