# The program for the compute DSP (src/engine/vulkan/hexagon/dsp), one librife_dsp_v<generation>.so each in the build directory, and the library's side of the
# call to it. All parts are open and downloaded here (docs/hexagon.md, "Open parts"): LLVM for Hexagon as Qualcomm builds and publishes it, with the headers of
# picolibc, and the interface of FastRPC.
set(RIFE_HEXAGON_LLVM "$ENV{RIFE_HEXAGON_LLVM}" CACHE PATH "LLVM 23.1.6 for Hexagon, from github.com/qualcomm/toolchain_for_hexagon; default: downloaded, 195 MB")
if(NOT RIFE_HEXAGON_LLVM)
  if(NOT "${CMAKE_HOST_SYSTEM_NAME}-${CMAKE_HOST_SYSTEM_PROCESSOR}" STREQUAL "Linux-x86_64")
    message(FATAL_ERROR "The program for the DSP is built on Linux x86-64, or with RIFE_HEXAGON_LLVM")
  endif()
  set(archive clang+llvm-23.1.6-cross-hexagon-unknown-linux-musl)
  rife_download(hexagon-llvm-23.1.6
                https://artifacts.codelinaro.org/artifactory/codelinaro-toolchain-for-hexagon/23.1.6/${archive}_x86_64-linux-gnu.tar.zst
                cfa906c906478b4a60ebb75cf6912470960d35086f075d3db4af7016481cd2d1 dir)
  set(RIFE_HEXAGON_LLVM ${dir}/${archive}/x86_64-linux-gnu)
endif()
set(RIFE_FASTRPC cee3789f0dad7238908acf3c6fded7d17a71ba6a)
set(RIFE_FASTRPC_INCLUDE "$ENV{RIFE_FASTRPC_INCLUDE}" CACHE PATH "Folder inc of github.com/qualcomm/fastrpc; default: downloaded")
if(NOT RIFE_FASTRPC_INCLUDE)
  rife_download(fastrpc-${RIFE_FASTRPC} https://github.com/qualcomm/fastrpc/archive/${RIFE_FASTRPC}.tar.gz
                71f8294aebc9ad0a440293ae64976e9a0610d97235234639d7c0eef2c83acec6 dir)
  set(RIFE_FASTRPC_INCLUDE ${dir}/fastrpc-${RIFE_FASTRPC}/inc)
endif()

function(rife_dsp_program)
  set(dsp ${PROJECT_SOURCE_DIR}/src/engine/vulkan/hexagon/dsp)
  set(out ${CMAKE_BINARY_DIR}/dsp)
  file(MAKE_DIRECTORY ${out})
  file(GLOB headers ${dsp}/*.h)
  set(clang ${RIFE_HEXAGON_LLVM}/bin/clang --no-default-config --target=hexagon)
  foreach(generation IN ITEMS v68 v69 v73 v75 v79 v81)
    set(program ${CMAKE_BINARY_DIR}/librife_dsp_${generation}.so)
    set(objects)
    foreach(name IN ITEMS main rt net)
      set(object ${out}/${generation}_${name}.o)
      # -fno-strict-aliasing: vectors and scalars share memory. -fno-unroll-loops: the code says itself which loops are written out. -fno-builtin: LLVM makes a memcpy of a loop that copies vectors, and that reads the on-chip memory a register at a time, 40 times slower. The last option: messages name their file without the folders of the computer that builds it
      add_custom_command(
        OUTPUT ${object}
        COMMAND ${clang} -mcpu=hexagon${generation} -mhvx -mhvx-length=128b -mhvx-ieee-fp -G0 -fpic -O3 -fno-strict-aliasing -fno-unroll-loops -fno-builtin -fvisibility=hidden -Wall -Wno-unused-function
                -nostdlibinc -isystem ${RIFE_HEXAGON_LLVM}/target/picolibc/hexagon-unknown-none-elf/include -isystem ${RIFE_FASTRPC_INCLUDE}
                -ffile-prefix-map=${PROJECT_SOURCE_DIR}/= -c ${dsp}/${name}.c -o ${object}
        DEPENDS ${dsp}/${name}.c ${headers}
        VERBATIM)
      list(APPEND objects ${object})
    endforeach()
    # The phone's loader has the C library ready and wants pages of 4 KB, code and constants in one piece. Division and the like come from LLVM's compiler-rt
    add_custom_command(
      OUTPUT ${program}
      COMMAND ${RIFE_HEXAGON_LLVM}/bin/ld.lld -shared -Bsymbolic -soname librife_dsp_${generation}.so --hash-style=sysv -z max-page-size=4096 -z norelro
              --no-rosegment -z separate-loadable-segments --gc-sections --exclude-libs ALL --strip-all ${objects}
              ${RIFE_HEXAGON_LLVM}/lib/clang/23/lib/hexagon-unknown-linux-musl/libclang_rt.builtins.a -o ${program}
      DEPENDS ${objects}
      VERBATIM)
    list(APPEND programs ${program})
  endforeach()
  add_custom_target(rife_dsp ALL DEPENDS ${programs})
endfunction()
rife_dsp_program()

function(rife_uses_hexagon name)
  target_sources(${name} PRIVATE src/engine/vulkan/hexagon/filters.cpp src/engine/vulkan/hexagon/hexagon.cpp src/engine/vulkan/hexagon/network.cpp)
  target_include_directories(${name} SYSTEM PRIVATE ${RIFE_FASTRPC_INCLUDE})
  target_compile_definitions(${name} PUBLIC RIFE_HEXAGON)
  add_dependencies(${name} rife_dsp)
endfunction()
