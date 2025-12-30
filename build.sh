#!/bin/bash
set -eo pipefail

if [[ -z "$ROM_TYPE" || ( "$ROM_TYPE" != "aosp" && "$ROM_TYPE" != "miui" && "$ROM_TYPE" != "oplus" ) ]]; then
  echo "Invalid or missing ROM_TYPE: '$ROM_TYPE'."
  echo "Please set ROM_TYPE to one of: aosp, miui, oplus"
  exit 1
fi

DIR=$(pwd)
OUT_DIR="out_$ROM_TYPE"
ARTIFACT_DIR="${OUT_DIR}/artifact"
ZIMAGE_DIR="${OUT_DIR}/arch/arm64/boot"
BUILD_START=$(date +"%s")

KERNEL_DEFCONFIG="${TARGET_DEVICE}_defconfig"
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
    exit 1
fi

# Update CONFIG_LOCALVERSION with kernel name and release tag
if [[ -n "$RELEASE_TAG" ]]; then
  echo "Updating CONFIG_LOCALVERSION to -${KERNEL_NAME}-${RELEASE_TAG}"
  sed -i -e "s/CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION=\"-${KERNEL_NAME}-${RELEASE_TAG}\"/" "$CONFIG_DIR/$KERNEL_DEFCONFIG"
fi

[[ -d "anykernel" ]] && echo "Removing existing anykernel..." && rm -rf anykernel
echo "Cloning anykernel from remote..." && git clone "https://github.com/UdayKumarChunduru/anykernel.git" "$DIR/anykernel" || exit 1

# Debugging
echo "TARGET DEVICE: $TARGET_DEVICE"
echo "ROM TYPE: $ROM_TYPE"
echo "KPM: $KPM"
echo "KERNEL ZIP FILENAME: $ZIP_NAME"

export PATH="$DIR/clang/bin:$PATH"
export KBUILD_BUILD_USER="Uday"
export KBUILD_BUILD_HOST="GitHub"
export KBUILD_BUILD_TIMESTAMP="$(TZ=Asia/Kolkata date)"
export KBUILD_COMPILER_STRING="$($DIR/clang/bin/clang --version | head -n 1 | perl -pe 's///gs' | sed -e 's/  / /g' -e 's/[[:space:]]$//')"
export CLANG_VERSION=$(echo "$KBUILD_COMPILER_STRING" | grep -o 'clang version [^(]*([^)]*)')
export MAKE_ARGS="ARCH=arm64 SUBARCH=arm64 O="$OUT_DIR" CC=clang CROSS_COMPILE=aarch64-linux-gnu- CROSS_COMPILE_ARM32=arm-linux-gnueabi- CROSS_COMPILE_COMPAT=arm-linux-gnueabi- CLANG_TRIPLE=aarch64-linux-gnu- LLVM=1 LLVM_IAS=1 AR=llvm-ar NM=llvm-nm OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip LD=ld.lld PYTHON=python3"
export KCFLAGS="-w"

echo "Clang: $CLANG_VERSION"
echo "Cleaning previous build..."
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

if [[ "$ROM_TYPE" == "miui" || "$ROM_TYPE" == "oplus" ]]; then
  echo "Adjusting panel dimensions for HyperOS or OPLUS..."

  # MIUI-specific panel dimensions patches
  sed -i 's/qcom,mdss-pan-physical-width-dimension = <70>;$/qcom,mdss-pan-physical-width-dimension = <695>;/' arch/arm64/boot/dts/vendor/qcom/dsi-panel-l11r-38-08-0a-dsc-cmd.dtsi
  sed -i 's/qcom,mdss-pan-physical-height-dimension = <155>;$/qcom,mdss-pan-physical-height-dimension = <1546>;/' arch/arm64/boot/dts/vendor/qcom/dsi-panel-l11r-38-08-0a-dsc-cmd.dtsi

  # OPLUS-specific configurations
  if [[ "$ROM_TYPE" == "oplus" ]]; then
    echo "Applying OPLUS specific configurations..."
    grep -q "# CONFIG_OPLUS_PORT is not set" "$CONFIG_DIR/$KERNEL_DEFCONFIG" && \
    sed -i -e '/# CONFIG_OPLUS_PORT is not set/c\CONFIG_OPLUS_PORT=y' "$CONFIG_DIR/$KERNEL_DEFCONFIG" || \
    (grep -q "CONFIG_OPLUS_PORT" "$CONFIG_DIR/$KERNEL_DEFCONFIG" || echo "CONFIG_OPLUS_PORT=y" >> "$CONFIG_DIR/$KERNEL_DEFCONFIG")

    $DIR/scripts/config --file $OUT_DIR/.config -e CONFIG_OPLUS_PORT
  fi
fi

if [[ "$KPM" == "true" ]]; then
  for config in KPM KALLSYMS KALLSYMS_ALL; do
    grep -q "# $config is not set" "$CONFIG_DIR/$KERNEL_DEFCONFIG" && \
    sed -i -e "/# $config is not set/c\\CONFIG_$config=y" "$CONFIG_DIR/$KERNEL_DEFCONFIG" || \
    (grep -q "CONFIG_$config" "$CONFIG_DIR/$KERNEL_DEFCONFIG" || echo "CONFIG_$config=y" >> "$CONFIG_DIR/$KERNEL_DEFCONFIG")
  done

  $DIR/scripts/config --file $OUT_DIR/.config -e KPM -e KALLSYMS -e KALLSYMS_ALL
fi

# Kernel compilation
echo "Starting kernel compilation for $ROM_TYPE..."
make $MAKE_ARGS KCFLAGS="$KCFLAGS" "$MAKE_DEFCONFIG"
make $MAKE_ARGS KCFLAGS="$KCFLAGS" -j$(nproc --all)

# List Generated Images
du -h "$ZIMAGE_DIR"/* | sort -h
[[ -f "$ZIMAGE_DIR/dtb.img" ]] && { mv "$ZIMAGE_DIR/dtb.img" "$ZIMAGE_DIR/dtb"; } || find "$ZIMAGE_DIR/dts" -name '*.dtb' -exec cat {} + > "$ZIMAGE_DIR/dtb"

# KPM patch
if [[ "$KPM" == "true" ]]; then
  echo "🔧 Patching KPM for $ROM_TYPE..."
  cd "$ZIMAGE_DIR"  || exit 1
  curl -LSs "https://github.com/SukiSU-Ultra/SukiSU_KernelPatch_patch/releases/download/0.12.0/patch_linux" -o patch
  chmod +x patch
  [[ -f "Image.gz" ]] && { rm Image.gz; } || :
  ./patch
  # [[ -f "Image.gz" ]] && { rm Image.gz && gzip -c oImage > Image.gz; } || :
  [[ -f "Image" ]] && { rm Image && mv oImage Image; } || :
  cd "$DIR"
fi

# Artifact preparation
echo "Preparing $ROM_TYPE artifacts..."
mkdir -p "$ARTIFACT_DIR"
[[ -f "$ZIMAGE_DIR/Image" ]] && cp -fp "$ZIMAGE_DIR/Image" "$ARTIFACT_DIR" || echo "Warning: Image not found, skipping..."
[[ -f "$ZIMAGE_DIR/dtbo.img" ]] && cp -fp "$ZIMAGE_DIR/dtbo.img" "$ARTIFACT_DIR" || echo "Warning: dtbo.img not found, skipping..."
[[ -f "$ZIMAGE_DIR/dtb" ]] && cp -fp "$ZIMAGE_DIR/dtb" "$ARTIFACT_DIR" || echo "Warning: dtb not found, skipping..."
cp -rp ./anykernel/* "$ARTIFACT_DIR"

# Create ZIP
cd "$ARTIFACT_DIR" || exit 1
echo "Creating ZIP: $ZIP_NAME"
# zip -r9 "$ZIP_NAME" *
7z a -tzip -mm=Deflate -mx=9 -mfb=258 -mpass=15 -mmt=on -bb3 "$ZIP_NAME" *

# Set environment variables for GitHub Artifact upload
echo "ZIP_NAME_${ROM_TYPE^^}_${SANITIZED_BRANCH}=$ZIP_NAME" >> "$GITHUB_ENV"
echo "ZIP_PATH_${ROM_TYPE^^}_${SANITIZED_BRANCH}=$DIR/$ARTIFACT_DIR/$ZIP_NAME" >> "$GITHUB_ENV"

# Telegram
[ -f "$GITHUB_WORKSPACE/tg_service.sh" ] && bash "$GITHUB_WORKSPACE/tg_service.sh" || :

cd $DIR

# Build done
BUILD_END=$(date +"%s")
DIFF=$((BUILD_END - BUILD_START))
echo "$ROM_TYPE build completed in $((DIFF / 60)) minute(s) and $((DIFF % 60)) seconds"
