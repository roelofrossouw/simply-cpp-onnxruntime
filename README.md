# simply-cpp-onnxruntime

Prebuilt ONNX Runtime (GPU/CUDA build), repackaged as an apt package.

This exists so `simply-cpp-ai` (and anything else that needs ONNX Runtime) can
depend on a normal system package on Linux instead of downloading and unpacking
a release tarball by hand at configure time. There's no C++ source here - it's
just Microsoft's own ONNX Runtime release, repackaged as a `.deb`.

On macOS, use Homebrew's own `onnxruntime` formula instead - this package is
Linux/apt only.

## Install

```bash
curl -fsSL https://apt.roelof.co.za/setup.sh | bash -s -- --cuda   # also NVIDIA's CUDA repository
sudo apt -y install simply-cpp-onnxruntime
```

This installs headers to `/usr/include/onnxruntime` and the shared libraries to
`/usr/lib`, so `find_package(onnxruntime CONFIG REQUIRED)` (or plain
`-lonnxruntime`) works the same way it would with any other apt-installed
library.

## Requirements

The packaged build is ONNX Runtime's GPU/CUDA variant, but `simply-cpp-onnxruntime`
depends on nothing CUDA: without CUDA it runs models on the CPU (its CPU
execution provider), so a machine without a GPU installs it as it is.

On a machine with an NVIDIA GPU (and its driver), also install
`simply-cpp-onnxruntime-cuda`. It has no files of its own; it depends on what the
CUDA provider (`libonnxruntime_providers_cuda.so`) loads, as packages: the CUDA 13
runtime, cuBLAS and cuRAND (`cuda-cudart-13-x`, `libcublas-13-x`,
`libcurand-13-x`: Ubuntu's multiverse has 13-1, NVIDIA's repository later ones)
and cuDNN 9 (`libcudnn9-cuda-13` from NVIDIA's repository, `setup.sh --cuda`,
else Ubuntu's `nvidia-cudnn` installer).

```bash
sudo apt -y install simply-cpp-onnxruntime-cuda   # GPU machines only
```

## Publishing a new version

Bump `VERSION.txt` to the ONNX Runtime release to package (must have a
`onnxruntime-linux-x64-gpu_cuda13-<version>.tgz` asset on
[the upstream releases page](https://github.com/microsoft/onnxruntime/releases)),
commit, then:

```bash
scripts/deploy.sh          # publishes both packages to noble/resolute in one shot
```
