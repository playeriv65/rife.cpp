# Compiles the kernels of src/engine/shaders with Slang and embeds them. One version of the compiler for everybody: another one makes other kernels.
set(RIFE_SLANG_VERSION 2026.24.2)
set(RIFE_SLANGC "$ENV{RIFE_SLANGC}" CACHE FILEPATH "Slang compiler ${RIFE_SLANG_VERSION}; default: downloaded")
set(RIFE_VULKAN_HEADERS "$ENV{RIFE_VULKAN_HEADERS}" CACHE PATH "Include directory of Vulkan-Headers 1.4.370 or later; default: downloaded")

if(NOT RIFE_SLANGC)
  set(system ${CMAKE_HOST_SYSTEM_NAME}-${CMAKE_HOST_SYSTEM_PROCESSOR})
  if(system STREQUAL "Linux-x86_64")
    set(archive linux-x86_64.tar.gz)
    set(hash 3f44ec49175057f46ec4391d632c0ee32088e44c84b621694f744684cf39bafc)
  elseif(system STREQUAL "Linux-aarch64")
    set(archive linux-aarch64.tar.gz)
    set(hash baed51d976d78514d89d1715cc5a6420ac1b4374d909c3f4326558cd5dd3d830)
  elseif(system STREQUAL "Windows-AMD64")
    set(archive windows-x86_64.zip)
    set(hash fb138ece3d9d67ecd34006a19cd08e60e089e3bbe2fab6949f6ae7f09bada757)
  elseif(system STREQUAL "Windows-ARM64")
    set(archive windows-aarch64.zip)
    set(hash 0f4e74481824491232c5c58b7c73a88893436747ff17436f89f7772686bea05c)
  elseif(system STREQUAL "Darwin-arm64")
    set(archive macos-aarch64.tar.gz)
    set(hash e32ec16326f23a1fe707d8006c185497f74e85075645ecf87c628d7d7b1f362f)
  else()
    message(FATAL_ERROR "No Slang compiler is known for ${system}: set RIFE_SLANGC")
  endif()
  rife_download(slang-${RIFE_SLANG_VERSION}
                https://github.com/shader-slang/slang/releases/download/v${RIFE_SLANG_VERSION}/slang-${RIFE_SLANG_VERSION}-${archive} ${hash} dir)
  set(RIFE_SLANGC ${dir}/bin/slangc${CMAKE_HOST_EXECUTABLE_SUFFIX})
endif()
execute_process(COMMAND ${RIFE_SLANGC} -version OUTPUT_VARIABLE found ERROR_VARIABLE found RESULT_VARIABLE failed)
if(failed OR NOT found MATCHES "${RIFE_SLANG_VERSION}")
  message(FATAL_ERROR "${RIFE_SLANGC} is not Slang ${RIFE_SLANG_VERSION}: ${found}")
endif()

# rife_kernels(<target> <directory> <function> [<define> ...] [WITHOUT <names>]): an object library with the kernels that <directory>/kernels.txt names, compiled with the
# defines, as the result of <function>, a map from their names; without those whose names match the expression. They lie in it as one piece, compressed (pack_kernels.cmake)
function(rife_kernels target source function)
  cmake_parse_arguments(PARSE_ARGV 3 arg "" WITHOUT "")
  set(engine ${PROJECT_SOURCE_DIR}/src/engine)
  set(out ${CMAKE_CURRENT_BINARY_DIR}/${target})
  file(MAKE_DIRECTORY ${out})
  file(GLOB sources CONFIGURE_DEPENDS ${engine}/shaders/*.slang ${engine}/shaders/*.h ${source}/*.slang)
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${source}/kernels.txt)
  file(STRINGS ${source}/kernels.txt lines REGEX "^[^#]")
  set(fp32 ${lines}) # for GPUs without 16-bit arithmetic
  list(FILTER fp32 INCLUDE REGEX " ALSO_FP32$")
  list(TRANSFORM fp32 REPLACE "^([^ ]+)(.*) ALSO_FP32$" "\\1_fp32_only\\2 NO_FP16")
  list(TRANSFORM lines REPLACE " ALSO_FP32$" "")
  foreach(line IN LISTS lines fp32)
    string(REGEX REPLACE "#.*" "" line "${line}")
    string(REGEX MATCHALL "[^ \t]+" line "${line}")
    list(LENGTH line n)
    if(n LESS 2)
      continue()
    endif()
    list(POP_FRONT line name file)
    if(file STREQUAL "places" AND "EMULATE=1" IN_LIST arg_UNPARSED_ARGUMENTS) # asks a driver that has the matrix step
      continue()
    endif()
    if(arg_WITHOUT AND name MATCHES "${arg_WITHOUT}")
      continue()
    endif()
    list(TRANSFORM line PREPEND -D OUTPUT_VARIABLE defines)
    foreach(define IN LISTS arg_UNPARSED_ARGUMENTS)
      list(APPEND defines -D${define})
    endforeach()
    add_custom_command(
      OUTPUT ${out}/${name}.spv
      COMMAND ${RIFE_SLANGC} ${source}/${file}.slang -target spirv -profile spirv_1_3 -entry main -stage compute -O0 -obfuscate -Wno-41012 -I ${engine}/shaders ${defines}
              -o ${out}/${name}.spv
      DEPENDS ${sources}
      COMMENT "Kernel ${name}"
      VERBATIM)
    list(APPEND names ${name})
    list(APPEND files ${out}/${name}.spv)
  endforeach()
  list(JOIN names , names)
  add_custom_command(
    OUTPUT ${out}/kernels.cpp
    COMMAND ${CMAKE_COMMAND} -DNAMES=${names} -DFUNCTION=${function} -DINCLUDE=${engine}/vulkan/unpack.h -P ${PROJECT_SOURCE_DIR}/cmake/pack_kernels.cmake
    WORKING_DIRECTORY ${out}
    DEPENDS ${files} ${PROJECT_SOURCE_DIR}/cmake/pack_kernels.cmake
    VERBATIM)
  add_library(${target} OBJECT ${out}/kernels.cpp)
endfunction()

if(NOT RIFE_VULKAN_HEADERS)
  rife_download(vulkan-headers-1.4.370 https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/vulkan-sdk-1.4.370.0.tar.gz
                e5c30210ffe513138552c12f5e3cc98224c9982df6ed93a4b7c76e7a8524ac1e dir)
  set(RIFE_VULKAN_HEADERS ${dir}/Vulkan-Headers-vulkan-sdk-1.4.370.0/include)
endif()
