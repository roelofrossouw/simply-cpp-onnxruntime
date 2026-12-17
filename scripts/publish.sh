#!/bin/bash
#~~~~~~~~~~
# Downloads the pinned ONNX Runtime GPU/CUDA release, packages it as the
# simply-cpp-onnxruntime .deb, and publishes it into the apt repo for every
# distribution. The binary itself isn't tied to a particular Ubuntu release,
# so one build covers noble/resolute alike - run this on any one build
# server (deploy.sh defaults to build-resolute).
#
# Run this in the directory deploy.sh synced it to (/var/www/build/sc-onnxruntime).

set -euo pipefail

version=$(tr -d ' \t\n' < VERSION.txt)
# SHA256.txt is the checksum of the tarball below, as GitHub publishes it for the release asset
# (gh api repos/microsoft/onnxruntime/releases/tags/v<version>: .assets[].digest). Change it with VERSION.txt.
checksum=$(tr -d ' \t\n' < SHA256.txt)
variant="gpu_cuda13"
tarball="onnxruntime-linux-x64-${variant}-${version}.tgz"
url="https://github.com/microsoft/onnxruntime/releases/download/v${version}/${tarball}"
package="simply-cpp-onnxruntime"
# A packaging revision (REVISION.txt) when the same upstream version is packaged again, such as
# with a copyright file: 3.5.0-1~noble sorts after 3.5.0~noble.
revision=$( [ -f REVISION.txt ] && tr -d ' \t\n' < REVISION.txt || true)
package_version="${version}${revision:+-$revision}"
deb_file="${package}_${package_version}_amd64.deb"

mkdir -p work
if [ ! -f "work/$tarball" ]; then
    echo "Downloading $url"
    wget -q -O "work/$tarball" "$url"
fi

# The release as published, or nothing: a cached or freshly downloaded tarball that doesn't match
# SHA256.txt is removed and not packaged.
if ! echo "$checksum  work/$tarball" | sha256sum -c --quiet -; then
    echo "$tarball doesn't match SHA256.txt: not packaged" >&2
    rm -f "work/$tarball"
    exit 1
fi

rm -rf pkg work/extracted
mkdir -p pkg/DEBIAN pkg/usr/include work/extracted
tar xzf "work/$tarball" --no-same-owner -C work/extracted
extracted_dir=$(find work/extracted -mindepth 1 -maxdepth 1 -type d)

cp -r --preserve=mode,timestamps,links "$extracted_dir/include" "pkg/usr/include/onnxruntime"
mkdir -p pkg/usr/lib
cp -r --preserve=mode,timestamps,links "$extracted_dir"/lib/. pkg/usr/lib/

# Microsoft's own exported onnxruntimeTargets-release.cmake hardcodes
# ${_IMPORT_PREFIX}/lib64/... for IMPORTED_LOCATION even though the tarball's
# own directory is "lib" - a real upstream mismatch, not something specific
# to how we're installing it. /usr/lib64 already exists as a real directory
# on these systems (just the dynamic linker symlink), so add the one file
# consumers actually need there rather than replacing the directory.
mkdir -p pkg/usr/lib64
for so in pkg/usr/lib/libonnxruntime.so.*.*.*; do
    ln -sf "../lib/$(basename "$so")" "pkg/usr/lib64/$(basename "$so")"
done

cat > pkg/DEBIAN/control <<EOF
Package: $package
Version: $package_version
Architecture: amd64
Section: libs
Priority: optional
Maintainer: Roelof Rossouw
Description: Prebuilt ONNX Runtime (GPU/CUDA build), repackaged for apt
 Headers and shared libraries from Microsoft's official ONNX Runtime
 $variant release, so it can be installed like any other system
 dependency instead of downloaded and unpacked by hand.
EOF

cat > pkg/DEBIAN/postinst <<'EOF'
#!/bin/sh
set -e
ldconfig
EOF

cat > pkg/DEBIAN/postrm <<'EOF'
#!/bin/sh
set -e
ldconfig
EOF

chmod 755 pkg/DEBIAN/postinst pkg/DEBIAN/postrm

# copyright <package directory> <package name>: upstream's licence, which it asks to ship with the
# binaries, where Debian keeps one (/usr/share/doc/<package>/copyright).
copyright() {
    install -d "$1/usr/share/doc/$2"
    {
        echo "$2 packages ONNX Runtime $version (https://github.com/microsoft/onnxruntime), licensed under MIT (its third-party notices follow the licence)."
        echo "The packaging scripts (https://github.com/roelofrossouw/simply-cpp-onnxruntime) are Apache-2.0."
        echo
        echo "----- ONNX Runtime: LICENSE -----"
        cat "$extracted_dir/LICENSE"
        echo
        echo "----- ONNX Runtime: ThirdPartyNotices.txt -----"
        cat "$extracted_dir/ThirdPartyNotices.txt"
    } > "$1/usr/share/doc/$2/copyright"
}
copyright pkg "$package"

dpkg-deb --build --root-owner-group pkg "$deb_file"

# simply-cpp-onnxruntime-cuda: nothing of its own, only what ONNX Runtime's CUDA provider needs, as
# packages: the CUDA 13 runtime, cuBLAS and cuRAND (Ubuntu's multiverse has 13-1; NVIDIA's
# repository, setup.sh --cuda, has later ones) and cuDNN 9 (NVIDIA's libcudnn9-cuda-13, else
# Ubuntu's nvidia-cudnn installer). For a GPU machine only: simply-cpp-onnxruntime itself depends on
# none of it, so a machine without a GPU runs the models on the CPU with no CUDA installed.
cuda_package="${package}-cuda"
cuda_deb_file="${cuda_package}_${package_version}_amd64.deb"
cuda_alternatives() { # cuda_alternatives libcublas -> "libcublas-13-1 | libcublas-13-5 | ..."
    local list=""
    for minor in 1 5 4 3 2 0; do list="${list:+$list | }$1-13-$minor"; done
    echo "$list"
}
rm -rf pkg-cuda
mkdir -p pkg-cuda/DEBIAN
cat > pkg-cuda/DEBIAN/control <<CONTROL
Package: $cuda_package
Version: $package_version
Architecture: amd64
Section: libs
Priority: optional
Maintainer: Roelof Rossouw
Depends: $package (= $package_version), $(cuda_alternatives cuda-cudart), $(cuda_alternatives libcublas), $(cuda_alternatives libcurand), libcudnn9-cuda-13 | nvidia-cudnn
Description: CUDA libraries for simply-cpp-onnxruntime's CUDA provider
 Installs the CUDA 13 runtime, cuBLAS, cuRAND and cuDNN 9 as packages, so ONNX
 Runtime's CUDA execution provider can run models on an NVIDIA GPU. Only for a
 machine with one: without it, simply-cpp-onnxruntime runs models on the CPU.
CONTROL
copyright pkg-cuda "$cuda_package"
dpkg-deb --build --root-owner-group pkg-cuda "$cuda_deb_file"

pushd /var/www/build/repo >/dev/null
export GNUPGHOME=/var/www/build/signing
# jammy left the default distributions 2026-11-18 (Roelof); SC_DISTS="jammy" publishes there on demand.
# noble deprecated 2026-12-17 (Roelof): resolute only by default; SC_DISTS="noble resolute" publishes there on demand.
for dist in ${SC_DISTS:-resolute}; do
    for each in "$package:$deb_file" "$cuda_package:$cuda_deb_file"; do
        name=${each%%:*} file=${each#*:}
        if reprepro list "$dist" "$name" | grep -q ": $name $package_version\$"; then
            echo "$dist: $name $package_version already published"
        else
            echo "$dist: publishing $name $package_version"
            reprepro remove "$dist" "$name" || true
            reprepro includedeb "$dist" "/var/www/build/sc-onnxruntime/$file"
        fi
    done
done
popd >/dev/null

echo "Done."
