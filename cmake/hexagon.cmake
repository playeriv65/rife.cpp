# The program for the compute DSP (src/engine/vulkan/hexagon/dsp), as librife_dsp_skel.so in the build directory, and the library's side of the call to it.
enable_language(C)
set(RIFE_HEXAGON_ARCH v81) # Snapdragon 8 Elite Gen 5
set(RIFE_HEXAGON_INCLUDES ${RIFE_HEXAGON_SDK}/incs ${RIFE_HEXAGON_SDK}/incs/stddef ${RIFE_HEXAGON_SDK}/ipc/fastrpc/incs)

function(rife_dsp_program)
  set(dsp ${PROJECT_SOURCE_DIR}/src/engine/vulkan/hexagon/dsp)
  set(out ${CMAKE_BINARY_DIR}/dsp)
  file(MAKE_DIRECTORY ${out})
  file(GLOB clang ${RIFE_HEXAGON_SDK}/tools/HEXAGON_Tools/*/Tools/bin/hexagon-clang)
  if(NOT clang)
    message(FATAL_ERROR "No hexagon-clang in ${RIFE_HEXAGON_SDK}/tools")
  endif()
  set(qurt ${RIFE_HEXAGON_SDK}/rtos/qurt/compute${RIFE_HEXAGON_ARCH}/include)
  list(TRANSFORM RIFE_HEXAGON_INCLUDES PREPEND -I OUTPUT_VARIABLE flags)
  add_custom_command(
    OUTPUT ${out}/rife_dsp.h ${out}/rife_dsp_stub.c ${out}/rife_dsp_skel.c
    COMMAND ${RIFE_HEXAGON_SDK}/ipc/fastrpc/qaic/bin/qaic -mdll ${flags} -o ${out} ${dsp}/rife_dsp.idl
    DEPENDS ${dsp}/rife_dsp.idl
    VERBATIM)
  # -fno-strict-aliasing: vectors and scalars share memory
  set(arch -m${RIFE_HEXAGON_ARCH} -mhvx=${RIFE_HEXAGON_ARCH} -mhmx -G0 -fpic)
  foreach(source IN ITEMS ${dsp}/main.c ${dsp}/rt.c ${dsp}/net.c ${out}/rife_dsp_skel.c)
    get_filename_component(name ${source} NAME_WE)
    add_custom_command(
      OUTPUT ${out}/${name}.o
      COMMAND ${clang} ${arch} -O3 -fno-strict-aliasing -Wall -Wno-unused-function ${flags} -I${qurt} -I${qurt}/qurt -I${qurt}/posix -I${out} -c ${source} -o ${out}/${name}.o
      DEPENDS ${source} ${dsp}/net.h ${dsp}/rt.h ${out}/rife_dsp.h
      VERBATIM)
    list(APPEND objects ${out}/${name}.o)
  endforeach()
  add_custom_command(
    OUTPUT ${CMAKE_BINARY_DIR}/librife_dsp_skel.so
    COMMAND ${clang} -m${RIFE_HEXAGON_ARCH} -G0 -fpic -shared -Wl,-Bsymbolic -Wl,--wrap=malloc -Wl,--wrap=calloc -Wl,--wrap=free -Wl,--wrap=realloc -Wl,--wrap=memalign
            -Wl,-soname,librife_dsp_skel.so ${objects} -lc -o ${CMAKE_BINARY_DIR}/librife_dsp_skel.so
    DEPENDS ${objects}
    VERBATIM)
  add_custom_target(rife_dsp ALL DEPENDS ${CMAKE_BINARY_DIR}/librife_dsp_skel.so)
endfunction()
rife_dsp_program()

set_source_files_properties(${CMAKE_BINARY_DIR}/dsp/rife_dsp_stub.c PROPERTIES GENERATED TRUE)
add_library(rife_dsp_call OBJECT ${CMAKE_BINARY_DIR}/dsp/rife_dsp_stub.c)
target_include_directories(rife_dsp_call SYSTEM PRIVATE ${RIFE_HEXAGON_INCLUDES})
add_dependencies(rife_dsp_call rife_dsp)

function(rife_uses_hexagon name)
  string(REPLACE v "" number ${RIFE_HEXAGON_ARCH})
  target_sources(${name} PRIVATE src/engine/vulkan/hexagon/filters.cpp src/engine/vulkan/hexagon/hexagon.cpp src/engine/vulkan/hexagon/network.cpp $<TARGET_OBJECTS:rife_dsp_call>)
  target_include_directories(${name} SYSTEM PRIVATE ${RIFE_HEXAGON_INCLUDES} ${CMAKE_BINARY_DIR}/dsp)
  target_compile_definitions(${name} PUBLIC RIFE_HEXAGON PRIVATE RIFE_HEXAGON_ARCH=0x${number})
  add_dependencies(${name} rife_dsp)
endfunction()
