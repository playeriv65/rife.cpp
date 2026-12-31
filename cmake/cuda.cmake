# The CUDA engine, a library of its own that `rife` opens when it is asked for (src/engine/cuda). Its kernels are compiled by nvcc 12.9, or come from a folder where
# src/engine/cuda/build.py has left them: they are the same for every system
set(RIFE_CUDA_KERNELS "" CACHE PATH "Folder with kernels.cpp of src/engine/cuda/build.py; default: compiled with RIFE_NVCC")
set(RIFE_NVCC "$ENV{RIFE_NVCC}" CACHE FILEPATH "nvcc of the CUDA toolkit 12.9; default on Linux: downloaded from NVIDIA")
set(RIFE_CUDA_GENERATIONS 75 80 90 120 CACHE STRING "Generations of GPUs that the kernels are compiled for")

if(NOT RIFE_CUDA_KERNELS)
  if(NOT RIFE_NVCC)
    if(NOT CMAKE_HOST_SYSTEM_NAME STREQUAL Linux OR NOT CMAKE_HOST_SYSTEM_PROCESSOR STREQUAL x86_64)
      message(FATAL_ERROR "RIFE_CUDA needs RIFE_NVCC here, or in RIFE_CUDA_KERNELS the kernels that were compiled under Linux")
    endif()
    set(toolkit ${CMAKE_BINARY_DIR}/_downloads/cuda-12.9.1) # the compiler, its headers, and those that they include
    foreach(part "nvcc 12.9.86 7a1a5b652e5ef85c82b721d10672fc9a2dbaab44e9bd3c65a69517bf53998c35" "cudart 12.9.79 1f6ad42d4f530b24bfa35894ccf6b7209d2354f59101fd62ec4a6192a184ce99"
                 "cccl 12.9.27 8b1a5095669e94f2f9afd7715533314d418179e9452be61e2fde4c82a3e542aa")
      separate_arguments(part)
      list(GET part 0 name)
      list(GET part 1 version)
      list(GET part 2 sha256)
      set(archive cuda_${name}-linux-x86_64-${version}-archive)
      rife_download(${archive} https://developer.download.nvidia.com/compute/cuda/redist/cuda_${name}/linux-x86_64/${archive}.tar.xz ${sha256} dir)
      if(NOT EXISTS ${toolkit}/${name})
        file(COPY ${dir}/${archive}/ DESTINATION ${toolkit})
        file(TOUCH ${toolkit}/${name})
      endif()
    endforeach()
    set(RIFE_NVCC ${toolkit}/bin/nvcc)
  endif()
  find_package(Python3 REQUIRED COMPONENTS Interpreter)
  set(RIFE_CUDA_KERNELS ${CMAKE_CURRENT_BINARY_DIR}/cuda_kernels)
  file(GLOB sources CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/src/engine/shaders/*.slang ${PROJECT_SOURCE_DIR}/src/engine/shaders/*.h ${PROJECT_SOURCE_DIR}/src/engine/shaders/kernels.txt
       ${PROJECT_SOURCE_DIR}/src/engine/cuda/*.cu ${PROJECT_SOURCE_DIR}/src/engine/cuda/*.h ${PROJECT_SOURCE_DIR}/src/engine/cuda/kernels.txt)
  add_custom_command(
    OUTPUT ${RIFE_CUDA_KERNELS}/kernels.cpp
    COMMAND Python3::Interpreter ${PROJECT_SOURCE_DIR}/src/engine/cuda/build.py --slangc ${RIFE_SLANGC} --nvcc ${RIFE_NVCC} --generations ${RIFE_CUDA_GENERATIONS} --out
            ${RIFE_CUDA_KERNELS}
    DEPENDS ${sources} ${PROJECT_SOURCE_DIR}/src/engine/cuda/build.py
    COMMENT "Kernels for CUDA"
    VERBATIM)
  add_custom_target(rife_cuda_kernels DEPENDS ${RIFE_CUDA_KERNELS}/kernels.cpp)
endif()

function(rife_cuda name kind)
  rife_library(${name} ${kind} src/engine/cuda/cuda.cpp src/engine/cuda/layers.cpp ${RIFE_CUDA_KERNELS}/kernels.cpp
               src/engine/vulkan/engine.cpp src/engine/vulkan/network.cpp src/engine/vulkan/tune.cpp src/engine/vulkan/weights.cpp)
  target_compile_definitions(${name} PUBLIC RIFE_CUDA)
  target_include_directories(${name} PRIVATE src/engine/cuda)
  rife_uses_vulkan(${name}) # its headers only: the names of types and formats
endfunction()
