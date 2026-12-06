@echo off
rem Sets up the toolchain gsplat's CUDA build needs, then runs the command given, or opens
rem a shell if none. Used once, to build gsplat from source (see the README, "Trained
rem splats"):
rem   Experiments\GaussianSplat\train\gsplat_env.bat python -m pip install --no-build-isolation --no-deps gsplat-1.5.3.tar.gz
rem (gsplat 1.5.3's source distribution, downloaded from PyPI).
rem The MSVC 14.44 toolset (v143) is picked because CUDA 13.1 accepts it; the CUDA toolkit
rem must match torch's major version (cu130), so 13.1 rather than the 12.0 on PATH. Only
rem the RTX 3090's architecture (8.6) is compiled, which keeps the build shorter.
set "VSDIR=C:\Program Files\Microsoft Visual Studio\18\Community"
call "%VSDIR%\VC\Auxiliary\Build\vcvars64.bat" -vcvars_ver=14.44 >nul || exit /b 1
set "CUDA_HOME=C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.1"
set "CUDA_PATH=%CUDA_HOME%"
set "PATH=%CUDA_HOME%\bin;%PATH%"
set "TORCH_CUDA_ARCH_LIST=8.6"
set DISTUTILS_USE_SDK=1
if "%~1"=="" (cmd /k) else (%*)
