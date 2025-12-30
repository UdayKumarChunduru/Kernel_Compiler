#!/bin/bash
set -eo pipefail

# Log all environment variables for debugging
echo "=============================================="
echo "JENKINS KERNEL BUILD"
echo "=============================================="
echo "Environment:"
echo "ROM_TYPE: $ROM_TYPE"
echo "KERNEL_BRANCH: $KERNEL_BRANCH"
echo "KERNEL_NAME: $KERNEL_NAME"
echo "KERNEL_SOURCE_URL: $KERNEL_SOURCE_URL"
echo "TARGET_DEVICE: $TARGET_DEVICE"
echo "CLANG: $CLANG"
echo "KPM: $KPM"
echo "RELEASE_TAG: $RELEASE_TAG"
echo "KERNEL_TYPE: $KERNEL_TYPE"
echo "BUILD_TIMESTAMP: $BUILD_TIMESTAMP"
echo "BUILD_NUMBER: $BUILD_NUMBER"
echo "WORKSPACE: $WORKSPACE"
echo "JOB_NAME: $JOB_NAME"
echo "=============================================="


SANITIZED_BRANCH=$(echo "$KERNEL_BRANCH" | sed 's/[^a-zA-Z0-9_]/_/g')
SANITIZED_ROM=$(echo "$ROM_TYPE" | tr '[:upper:]' '[:lower:]')

# Extract repo info from URL
if [[ "$KERNEL_SOURCE_URL" =~ https://github.com/([^/]+)/([^/.]+) ]]; then
  KERNEL_REPO_OWNER="${BASH_REMATCH[1]}"
  KERNEL_REPO_NAME="${BASH_REMATCH[2]%.git}"
else
  KERNEL_REPO_OWNER="unknown"
  KERNEL_REPO_NAME="unknown"
fi


BRANCH_PART=$(echo "$KERNEL_BRANCH" | grep -oi 'susfs' || true | tr '[:upper:]' '[:lower:]')


KPM_PART=$([[ "$KPM" == "true" ]] && echo "kpm" || true)

KERNEL_TYPE_LOWER=$(echo "$KERNEL_TYPE" | tr '[:upper:]' '[:lower:]')

ZIP_NAME="${KERNEL_NAME}"

# Add branch part if exists
[[ -n "$BRANCH_PART" ]] && ZIP_NAME="${ZIP_NAME}-${BRANCH_PART}"

# Add KPM part if enabled
[[ -n "$KPM_PART" ]] && ZIP_NAME="${ZIP_NAME}-${KPM_PART}"

# Generate ZIP name with ALL dynamic values
ZIP_NAME="${ZIP_NAME}-${TARGET_DEVICE}-${SANITIZED_ROM}-${KERNEL_TYPE_LOWER}-${RELEASE_TAG}-${BUILD_TIMESTAMP}.zip"

echo "Generated ZIP Name: $ZIP_NAME"
echo "Full Path: ${WORKSPACE}/build_outputs/${ZIP_NAME}"

# build directory
BUILD_DIR="${WORKSPACE}/build_${SANITIZED_ROM}_${SANITIZED_BRANCH}"
KERNEL_SOURCE_DIR="${BUILD_DIR}/kernel_source_${BUILD_NUMBER}"
OUT_DIR="${BUILD_DIR}/out_${SANITIZED_ROM}"
ARTIFACT_DIR="${OUT_DIR}/artifact"
CLANG_DIR="${WORKSPACE}/clang_cache/clang_${CLANG// /_}"

echo "Build Directory: $BUILD_DIR"
echo "Kernel Source: $KERNEL_SOURCE_DIR"
echo "Output Directory: $OUT_DIR"
echo "Artifact Directory: $ARTIFACT_DIR"
echo "Clang Directory: $CLANG_DIR"

# Create directories
mkdir -p "$BUILD_DIR" "$KERNEL_SOURCE_DIR" "$OUT_DIR" "$ARTIFACT_DIR" "$CLANG_DIR"

echo "Checking kernel source..."
echo "URL: $KERNEL_SOURCE_URL"
echo "Branch: $KERNEL_BRANCH"

cd "$KERNEL_SOURCE_DIR"

# Check if already cloned
if [[ ! -d ".git" ]]; then
    echo "Cloning fresh kernel source..."
    git clone --depth 1 --branch "$KERNEL_BRANCH" "$KERNEL_SOURCE_URL" . || {
        echo "Failed to clone repository"
        exit 1
    }
else
    echo "Reusing existing kernel source..."
    git reset --hard
    git clean -fd
    git checkout "$KERNEL_BRANCH"
    git pull origin "$KERNEL_BRANCH"
fi

# Get commit hash
COMMIT_HASH=$(git rev-parse --short HEAD)
echo "Kernel source ready. Commit: $COMMIT_HASH"

echo "Setting up AnyKernel..."
if [[ -d "anykernel" ]]; then
    echo "Updating existing AnyKernel..."
    cd anykernel
    git pull origin main || {
        echo "Could not update AnyKernel, removing..."
        cd ..
        rm -rf anykernel
        git clone "https://github.com/UdayKumarChunduru/anykernel.git" anykernel || echo "⚠️ Could not clone AnyKernel"
    }
    cd "$KERNEL_SOURCE_DIR"
else
    echo "Cloning AnyKernel from: https://github.com/UdayKumarChunduru/anykernel.git"
    git clone "https://github.com/UdayKumarChunduru/anykernel.git" anykernel || {
        echo "Could not clone AnyKernel, continuing..."
    }
fi

echo "Setting up kernel manager..."
for manager_file in managerpatch.sh nextpatch.sh ksupatch.sh; do
  if [[ -f "$manager_file" ]]; then
    echo "Found manager file: $manager_file"
    mv "$manager_file" setup_sumanager.sh
    chmod +x setup_sumanager.sh
    bash setup_sumanager.sh || echo "Manager setup may have failed"
    break
  fi
done

echo "Setting up Clang: $CLANG"

case "$CLANG" in
"aosp 21")
  CLANG_URL="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/508ea7dd0d8f681904d0422e98af9613aaabf180/clang-r574158.tar.gz"
  ;;
"aosp 20")
  CLANG_URL="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r547379.tar.gz"
  ;;
"WeebX Stable 20.0.0git")
  CLANG_URL="https://github.com/XSans0/WeebX-Clang/releases/download/WeebX-Clang-20.0.0git-release/WeebX-Clang-20.0.0git.tar.gz"
  ;;
"WeebX Stable 19.1.5")
  CLANG_URL="https://github.com/UdayKumarChunduru/WeebX-Clang/releases/download/WeebX-Clang-19.1.5-release/WeebX-Clang-19.1.5.tar.gz"
  ;;
"ZyC Stable 22.0.0git")
  CLANG_URL="https://github.com/ZyCromerZ/Clang/releases/download/22.0.0git-20250928-release/Clang-22.0.0git-20250928.tar.gz"
  ;;
"Neutron 19.0.0git")
  CLANG_URL="https://github.com/Neutron-Toolchains/clang-build-catalogue/releases/download/10032024/neutron-clang-10032024.tar.zst"
  ;;
*)
  echo "Unknown Clang option: $CLANG, falling back to aosp 20"
  CLANG_URL="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r547379.tar.gz"
  ;;
esac

# Download and extract Clang if not already cached
if [[ ! -f "$CLANG_DIR/bin/clang" ]]; then
  echo "Downloading Clang from: $CLANG_URL"
  cd "$CLANG_DIR"

  # Get file extension
  EXT="${CLANG_URL##*.}"
  OUTPUT_FILE="clang.$EXT"

  wget -q --show-progress --progress=bar:force:noscroll -O "$OUTPUT_FILE" "$CLANG_URL" || {
    echo "Failed to download Clang"
    exit 1
  }

  # Extract based on file type
  if [[ "$EXT" == "gz" ]]; then
    tar -xzf "$OUTPUT_FILE"
  elif [[ "$EXT" == "zst" ]]; then
    unzstd -d "$OUTPUT_FILE"
    [[ -f "clang.tar" ]] && tar -xf clang.tar && rm -f clang.tar
  else
    tar -xf "$OUTPUT_FILE"
  fi

  rm -f "$OUTPUT_FILE"
  echo "Clang setup complete"
else
  echo "Using cached Clang"
fi

# Add Clang to PATH
export PATH="$CLANG_DIR/bin:$PATH"

# Verify Clang
CLANG_VERSION=$(clang --version 2>/dev/null | head -n 1 || echo "Clang not found")
echo "Clang Version: $CLANG_VERSION"

if ! command -v clang &>/dev/null; then
    echo "Clang not found in PATH: $PATH"
    exit 1
fi

echo "Starting kernel compilation..."
cd "$KERNEL_SOURCE_DIR"

# Define output directory
export KBUILD_BUILD_USER="Jenkins"
export KBUILD_BUILD_HOST="KernelCI"
export KBUILD_BUILD_TIMESTAMP="$(TZ=Asia/Kolkata date)"
export KBUILD_COMPILER_STRING="$CLANG_VERSION"
export MAKE_ARGS="ARCH=arm64 SUBARCH=arm64 O=$OUT_DIR CC=clang CROSS_COMPILE=aarch64-linux-gnu- CROSS_COMPILE_ARM32=arm-linux-gnueabi- CROSS_COMPILE_COMPAT=arm-linux-gnueabi- CLANG_TRIPLE=aarch64-linux-gnu- LLVM=1 LLVM_IAS=1 AR=llvm-ar NM=llvm-nm OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip LD=ld.lld PYTHON=python3"
export KCFLAGS="-w"

# Clean previous build output but keep source
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

KERNEL_DEFCONFIG="${TARGET_DEVICE}_defconfig"
CONFIG_DIR=""
MAKE_DEFCONFIG=""

echo "Looking for defconfig: $KERNEL_DEFCONFIG"

# Check in standard locations (EXACTLY like your GitHub workflow)
if [[ -f "arch/arm64/configs/$KERNEL_DEFCONFIG" ]]; then
    CONFIG_DIR="arch/arm64/configs"
    MAKE_DEFCONFIG="$KERNEL_DEFCONFIG"
    echo "Using defconfig from: $CONFIG_DIR/$KERNEL_DEFCONFIG"
elif [[ -f "arch/arm64/configs/vendor/$KERNEL_DEFCONFIG" ]]; then
    CONFIG_DIR="arch/arm64/configs/vendor"
    MAKE_DEFCONFIG="vendor/$KERNEL_DEFCONFIG"
    echo "Using defconfig from: $CONFIG_DIR/$KERNEL_DEFCONFIG"
else
    echo "Error: $KERNEL_DEFCONFIG not found in standard locations!"
    echo "Checked: arch/arm64/configs/$KERNEL_DEFCONFIG"
    echo "Checked: arch/arm64/configs/vendor/$KERNEL_DEFCONFIG"
    exit 1
fi

DEFCONFIG_PATH="$CONFIG_DIR/$KERNEL_DEFCONFIG"

# Update CONFIG_LOCALVERSION with dynamic values
if [[ -n "$RELEASE_TAG" ]]; then
  echo "Updating CONFIG_LOCALVERSION to -${KERNEL_NAME}-${RELEASE_TAG}"
  sed -i -e "s/CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION=\"-${KERNEL_NAME}-${RELEASE_TAG}\"/" "$DEFCONFIG_PATH"
fi

# ROM-specific patches
if [[ "$ROM_TYPE" == "miui" || "$ROM_TYPE" == "oplus" ]]; then
  echo "Applying ROM-specific patches for $ROM_TYPE..."

  # MIUI/OPLUS panel dimension patches
  PANEL_DTS="arch/arm64/boot/dts/vendor/qcom/dsi-panel-l11r-38-08-0a-dsc-cmd.dtsi"
  if [[ -f "$PANEL_DTS" ]]; then
    sed -i 's/qcom,mdss-pan-physical-width-dimension = <70>;$/qcom,mdss-pan-physical-width-dimension = <695>;/' "$PANEL_DTS"
    sed -i 's/qcom,mdss-pan-physical-height-dimension = <155>;$/qcom,mdss-pan-physical-height-dimension = <1546>;/' "$PANEL_DTS"
    echo "Applied panel dimension patches"
  fi

  # OPLUS specific config
  if [[ "$ROM_TYPE" == "oplus" ]]; then
    echo "Applying OPLUS configurations..."
    if grep -q "# CONFIG_OPLUS_PORT is not set" "$DEFCONFIG_PATH"; then
      sed -i -e '/# CONFIG_OPLUS_PORT is not set/c\CONFIG_OPLUS_PORT=y' "$DEFCONFIG_PATH"
    elif ! grep -q "CONFIG_OPLUS_PORT" "$DEFCONFIG_PATH"; then
      echo "CONFIG_OPLUS_PORT=y" >>"$DEFCONFIG_PATH"
    fi
  fi
fi

# KPM configurations
if [[ "$KPM" == "true" ]]; then
  echo "Enabling KPM configurations..."
  for config in KPM KALLSYMS KALLSYMS_ALL; do
    if grep -q "# $config is not set" "$DEFCONFIG_PATH"; then
      sed -i -e "/# $config is not set/c\\CONFIG_$config=y" "$DEFCONFIG_PATH"
    elif ! grep -q "CONFIG_$config" "$DEFCONFIG_PATH"; then
      echo "CONFIG_$config=y" >>"$DEFCONFIG_PATH"
    fi
  done
fi

# Start compilation
echo "Running make $MAKE_DEFCONFIG..."
make $MAKE_ARGS KCFLAGS="$KCFLAGS" "$MAKE_DEFCONFIG" || {
    echo "Failed to run make $MAKE_DEFCONFIG"
    echo "Current directory: $(pwd)"
    echo "Defconfig path: $DEFCONFIG_PATH"
    echo "Make defconfig: $MAKE_DEFCONFIG"
    exit 1
}

echo "Compiling kernel with $(nproc --all) threads..."
make $MAKE_ARGS KCFLAGS="$KCFLAGS" -j$(nproc --all) || {
  echo "Kernel compilation failed"
  exit 1
}

echo "Kernel compilation successful!"

echo "Post-processing artifacts..."
ZIMAGE_DIR="${OUT_DIR}/arch/arm64/boot"

# List generated images
echo "Generated images:"
find "$ZIMAGE_DIR" -type f \( -name "Image*" -o -name "dtb*" -o -name "dtbo*" \) 2>/dev/null | while read file; do
  size=$(du -h "$file" 2>/dev/null | cut -f1 || echo "unknown")
  echo "   $size - $(basename "$file")"
done

# Process DTB
if [[ -f "$ZIMAGE_DIR/dtb.img" ]]; then
  mv "$ZIMAGE_DIR/dtb.img" "$ZIMAGE_DIR/dtb"
elif [[ -d "$ZIMAGE_DIR/dts" ]]; then
  find "$ZIMAGE_DIR/dts" -name '*.dtb' -exec cat {} + >"$ZIMAGE_DIR/dtb" 2>/dev/null || :
fi

# Apply KPM patch if enabled
if [[ "$KPM" == "true" ]]; then
  echo "Applying KPM patch..."
  cd "$ZIMAGE_DIR"
  KPM_PATCH_URL="https://github.com/SukiSU-Ultra/SukiSU_KernelPatch_patch/releases/download/0.12.2/patch_linux"
  wget -q -O patch "$KPM_PATCH_URL"
  chmod +x patch

  if [[ -f "Image.gz" ]]; then
    rm -f Image.gz
  fi

  ./patch || echo "KPM patch may have failed"

  if [[ -f "oImage" ]]; then
    rm -f Image
    mv oImage Image
  fi
  cd "$KERNEL_SOURCE_DIR"
fi

echo "Creating artifacts..."
mkdir -p "$ARTIFACT_DIR"

# Copy kernel images
[[ -f "$ZIMAGE_DIR/Image" ]] && cp -fp "$ZIMAGE_DIR/Image" "$ARTIFACT_DIR/" || echo "Image not found"
[[ -f "$ZIMAGE_DIR/dtbo.img" ]] && cp -fp "$ZIMAGE_DIR/dtbo.img" "$ARTIFACT_DIR/" || echo "dtbo.img not found"
[[ -f "$ZIMAGE_DIR/dtb" ]] && cp -fp "$ZIMAGE_DIR/dtb" "$ARTIFACT_DIR/" || echo "dtb not found"

# Copy AnyKernel files
if [[ -d "anykernel" ]]; then
  cp -rp anykernel/* "$ARTIFACT_DIR/" 2>/dev/null || :
fi

# Create ZIP
cd "$ARTIFACT_DIR"
echo "Creating ZIP: $ZIP_NAME"

# Check if 7z is available, use zip as fallback
if command -v 7z &>/dev/null; then
  7z a -tzip -mm=Deflate -mx=9 -mfb=258 -mpass=15 -mmt=on -bb3 "$ZIP_NAME" * || {
    echo "7z failed, trying zip..."
    zip -r9 "$ZIP_NAME" * || {
      echo "Failed to create ZIP"
      exit 1
    }
  }
else
  echo "7z not found, using zip..."
  zip -r9 "$ZIP_NAME" * || {
    echo "Failed to create ZIP"
    exit 1
  }
fi

# Move ZIP to workspace output directory
mkdir -p "${WORKSPACE}/build_outputs/${BUILD_NUMBER}"
mv "$ZIP_NAME" "${WORKSPACE}/build_outputs/${BUILD_NUMBER}/"

# Final Output
echo "=============================================="
echo "  BUILD COMPLETED SUCCESSFULLY!"
echo "=============================================="
echo "Artifact: $ZIP_NAME"
echo "Location: ${WORKSPACE}/build_outputs/${BUILD_NUMBER}/$ZIP_NAME"
echo "Commit: $COMMIT_HASH"
echo "Timestamp: $BUILD_TIMESTAMP"
echo "=============================================="

# Create success flag
touch "$BUILD_DIR/build_success.flag"

# Export artifact path for Jenkins
echo "ARTIFACT_PATH=${WORKSPACE}/build_outputs/$ZIP_NAME" >"$BUILD_DIR/artifact.env"
echo "ZIP_NAME=$ZIP_NAME" >>"$BUILD_DIR/artifact.env"
echo "COMMIT_HASH=$COMMIT_HASH" >>"$BUILD_DIR/artifact.env"

exit 0
