#!/usr/bin/env bash
set -euo pipefail

# Main directories
KERNEL_DIR="/home/mauegi/Work/linux"
OUT_DIR="$KERNEL_DIR/out"
AK3_DIR="$HOME/Work/AnyKernel3"
ZIP_OUT_DIR="$HOME/Work/releases"

# Toolchains (prioritizes Clang 14.0.7 with LLVM=1; falls back to local Samsung toolchain if not found)
CLANG14_DIR="$HOME/Work/toolchains/clang-r450784e"
SAMSUNG_CLANG_DIR="$KERNEL_DIR/toolchain/clang/host/linux-x86/clang-r349610-jopp"
SAMSUNG_GCC_DIR="$KERNEL_DIR/toolchain/gcc-cfp/gcc-cfp-jopp-only/aarch64-linux-android-4.9"

# Argument flags
CLEAN_BUILD=0
USE_KSU=0
for arg in "$@"; do
    case "$arg" in
        clean|--clean) CLEAN_BUILD=1 ;;
        ksu|--ksu) USE_KSU=1 ;;
    esac
done

cd "$KERNEL_DIR"

if [ "$CLEAN_BUILD" -eq 1 ]; then
    echo "[*] Limpando diretório out/..."
    rm -rf "$OUT_DIR"
fi

mkdir -p "$OUT_DIR"

# Environment variables required by Samsung kernel source (build_kernel.sh)
export PLATFORM_VERSION=11
export ANDROID_MAJOR_VERSION=r
export SEC_BUILD_CONF_VENDOR_BUILD_OS=13
export ARCH=arm64
export SUBARCH=arm64

if [ -d "$CLANG14_DIR/bin" ]; then
    echo "[*] Usando Clang 14.0.7 ($CLANG14_DIR) com LLVM=1..."
    export PATH="$CLANG14_DIR/bin:$PATH"
    MAKE_FLAGS=(
        O="$OUT_DIR"
        ARCH=arm64
        CC=clang
        CLANG_TRIPLE=aarch64-linux-gnu-
        CROSS_COMPILE=$HOME/Work/toolchains/aarch64-bin/aarch64-linux-gnu-
        CROSS_COMPILE_ARM32=arm-linux-gnueabi-
        KCFLAGS=-mstrict-align
    )
else
    echo "[*] Clang 14.0.7 não encontrado; usando toolchain local da Samsung..."
    export PATH="$SAMSUNG_CLANG_DIR/bin:$SAMSUNG_GCC_DIR/bin:$PATH"
    MAKE_FLAGS=(
        O="$OUT_DIR"
        ARCH=arm64
        CC=clang
        CLANG_TRIPLE=aarch64-linux-gnu-
        CROSS_COMPILE=aarch64-linux-android-
    )
fi

echo "[*] Gerando configuração base (exynos9830-x1slte_defconfig)..."
make -j"$(nproc)" "${MAKE_FLAGS[@]}" exynos9830-x1slte_defconfig

# Merge KernelSU fragment if requested
if [ "$USE_KSU" -eq 1 ]; then
    echo "[*] Habilitando fragmento KernelSU..."
    if [ -f "$KERNEL_DIR/arch/arm64/configs/ksu.config" ]; then
        ARCH=arm64 scripts/kconfig/merge_config.sh -m -O "$OUT_DIR" "$OUT_DIR/.config" "arch/arm64/configs/ksu.config"
    elif [ -f "$KERNEL_DIR/arch/arm64/configs/vendor/ksu.config" ]; then
        ARCH=arm64 scripts/kconfig/merge_config.sh -m -O "$OUT_DIR" "$OUT_DIR/.config" "arch/arm64/configs/vendor/ksu.config"
    fi
fi

# Required adjustments for Exynos 990 (x1s) to prevent bootloop / Knox issues
./scripts/config --file "$OUT_DIR/.config" \
    -d INIT_STACK_ALL_ZERO \
    -d INIT_STACK_ALL_PATTERN \
    -d RKP_CFP -d RKP_CFP_JOPP -d UH -d UH_RKP -d UH_RKP_FIMC_CHECK -d UH_LKM_BLOCK -d UH_PDBT -d SECURITY_DEFEX \
    -e EROFS_FS -e EROFS_FS_XATTR -e EROFS_FS_POSIX_ACL -e EROFS_FS_SECURITY -e EROFS_FS_ZIP

make -j"$(nproc)" "${MAKE_FLAGS[@]}" olddefconfig

echo "[*] Compilando o kernel (Image)..."
make -j"$(nproc)" "${MAKE_FLAGS[@]}" Image

IMAGE_PATH="$OUT_DIR/arch/arm64/boot/Image"
if [ ! -f "$IMAGE_PATH" ]; then
    echo "[!] Erro: $IMAGE_PATH não foi gerado."
    exit 1
fi

echo "[+] Compilação concluída: $IMAGE_PATH"

# Optional packaging with AnyKernel3 if the directory exists
if [ -d "$AK3_DIR" ]; then
    echo "[*] Empacotando no AnyKernel3..."
    mkdir -p "$ZIP_OUT_DIR"
    rm -f "$AK3_DIR/Image" "$AK3_DIR/Image.gz" "$AK3_DIR/Image.gz-dtb"
    cp "$IMAGE_PATH" "$AK3_DIR/Image"

    KSU_TAG=""
    [ "$USE_KSU" -eq 1 ] && KSU_TAG="-KSU"
    ZIP_NAME="OpenKernel-x1s${KSU_TAG}-$(date +%Y%m%d-%H%M).zip"

    (
        cd "$AK3_DIR"
        zip -r9 "$ZIP_OUT_DIR/$ZIP_NAME" . -x ".git*" "README.md" "*.zip"
    )
    echo "[+] Pacote flashável criado em: $ZIP_OUT_DIR/$ZIP_NAME"
fi
