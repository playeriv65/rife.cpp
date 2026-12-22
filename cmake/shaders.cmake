# Compiles the kernels of src/engine/shaders with Slang and embeds them. One version of the compiler for everybody: another one makes other kernels.
set(RIFE_SLANG_VERSION 2026.24.2)
set(RIFE_SLANGC "" CACHE FILEPATH "Slang compiler ${RIFE_SLANG_VERSION}; default: downloaded")
set(RIFE_VULKAN_HEADERS "" CACHE PATH "Include directory of Vulkan-Headers 1.4.370 or later; default: downloaded")

function(rife_download name url sha256 out) # unpacks an archive into the build directory
  set(dir ${CMAKE_BINARY_DIR}/_downloads/${name})
  if(NOT EXISTS ${dir})
    get_filename_component(file ${url} NAME)
    message(STATUS "Downloading ${url}")
    file(DOWNLOAD ${url} ${dir}.part/${file} EXPECTED_HASH SHA256=${sha256} TLS_VERIFY ON)
    file(ARCHIVE_EXTRACT INPUT ${dir}.part/${file} DESTINATION ${dir}.part)
    file(REMOVE ${dir}.part/${file})
    file(RENAME ${dir}.part ${dir})
  endif()
  set(${out} ${dir} PARENT_SCOPE)
endfunction()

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

# rife_shaders(<target> <directory> <function> [<define> ...]): the kernels that <directory>/kernels.txt names, compiled with the defines, as the result
# of <function>, a map from their names, in the target
function(rife_shaders target source function)
  set(engine ${PROJECT_SOURCE_DIR}/src/engine)
  set(out ${CMAKE_CURRENT_BINARY_DIR}/${target}_shaders)
  file(MAKE_DIRECTORY ${out})
  file(GLOB sources CONFIGURE_DEPENDS ${engine}/shaders/*.slang ${engine}/shaders/*.h ${source}/*.slang)
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${source}/kernels.txt)
  file(STRINGS ${source}/kernels.txt lines)
  foreach(line IN LISTS lines)
    string(REGEX REPLACE "#.*" "" line "${line}")
    string(REGEX MATCHALL "[^ \t]+" line "${line}")
    list(LENGTH line n)
    if(n LESS 2)
      continue()
    endif()
    list(POP_FRONT line name file)
    if(file STREQUAL "places" AND "EMULATE=1" IN_LIST ARGN) # asks a driver that has the matrix step
      continue()
    endif()
    list(TRANSFORM line PREPEND -D OUTPUT_VARIABLE defines)
    foreach(define IN LISTS ARGN)
      list(APPEND defines -D${define})
    endforeach()
    add_custom_command(
      OUTPUT ${out}/${name}.h
      COMMAND ${RIFE_SLANGC} ${source}/${file}.slang -target spirv -profile spirv_1_6 -entry main -stage compute -O0 -Wno-41012 -I ${engine}/shaders ${defines}
              -source-embed-style u32 -source-embed-name spirv_${name} -o ${out}/${name}.h
      COMMAND ${CMAKE_COMMAND} -DFILE=${out}/${name}.h -P ${PROJECT_SOURCE_DIR}/cmake/narrow_capability.cmake
      DEPENDS ${sources} ${PROJECT_SOURCE_DIR}/cmake/narrow_capability.cmake
      COMMENT "Kernel ${name}"
      VERBATIM)
    list(APPEND headers ${out}/${name}.h)
    string(APPEND includes "#include \"${name}.h\"\n")
    string(APPEND entries "      {\"${name}\", {spirv_${name}, sizeof(spirv_${name})}},\n")
  endforeach()
  file(CONFIGURE OUTPUT ${out}/kernels.cpp @ONLY CONTENT [[
#include "@PROJECT_SOURCE_DIR@/src/engine/vulkan/kernels.h"

#include <cstdint>

namespace {
@includes@}  // namespace

const std::map<std::string, Spirv>& @function@() {
  static const std::map<std::string, Spirv> all = {
@entries@  };
  return all;
}
]])
  target_sources(${target} PRIVATE ${out}/kernels.cpp ${headers})
endfunction()

if(NOT RIFE_VULKAN_HEADERS)
  rife_download(vulkan-headers-1.4.370 https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/vulkan-sdk-1.4.370.0.tar.gz
                e5c30210ffe513138552c12f5e3cc98224c9982df6ed93a4b7c76e7a8524ac1e dir)
  set(RIFE_VULKAN_HEADERS ${dir}/Vulkan-Headers-vulkan-sdk-1.4.370.0/include)
endif()
