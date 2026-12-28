# The program for the compute DSP (src/engine/vulkan/hexagon/dsp), one librife_dsp_v<generation>.so each in the build directory, and the library's side of the
# call to it.
enable_language(C)
set(RIFE_HEXAGON_INCLUDES ${RIFE_HEXAGON_SDK}/incs ${RIFE_HEXAGON_SDK}/incs/stddef ${RIFE_HEXAGON_SDK}/ipc/fastrpc/incs)

# Messages name their file: without the folders of the computer that builds it
set(RIFE_HEXAGON_NAMES -ffile-prefix-map=${CMAKE_BINARY_DIR}/= -ffile-prefix-map=${PROJECT_SOURCE_DIR}/=)

function(rife_dsp_program)
  set(dsp ${PROJECT_SOURCE_DIR}/src/engine/vulkan/hexagon/dsp)
  set(out ${CMAKE_BINARY_DIR}/dsp)
  file(MAKE_DIRECTORY ${out})
  file(GLOB clang ${RIFE_HEXAGON_SDK}/tools/HEXAGON_Tools/*/Tools/bin/hexagon-clang)
  if(NOT clang)
    message(FATAL_ERROR "No hexagon-clang in ${RIFE_HEXAGON_SDK}/tools")
  endif()
  get_filename_component(tools ${clang} DIRECTORY)
  list(TRANSFORM RIFE_HEXAGON_INCLUDES PREPEND -I OUTPUT_VARIABLE flags)
  add_custom_command(
    OUTPUT ${out}/rife_dsp.h ${out}/rife_dsp_stub.c ${out}/rife_dsp_skel.c
    COMMAND ${RIFE_HEXAGON_SDK}/ipc/fastrpc/qaic/bin/qaic -mdll ${flags} -o ${out} ${dsp}/rife_dsp.idl
    DEPENDS ${dsp}/rife_dsp.idl
    VERBATIM)
  foreach(generation IN ITEMS v73 v75 v79 v81)
    set(qurt ${RIFE_HEXAGON_SDK}/rtos/qurt/compute${generation}/include)
    set(program ${CMAKE_BINARY_DIR}/librife_dsp_${generation}.so)
    set(objects)
    foreach(source IN ITEMS ${dsp}/main.c ${dsp}/rt.c ${dsp}/net.c ${out}/rife_dsp_skel.c)
      get_filename_component(name ${source} NAME_WE)
      set(object ${out}/${generation}_${name}.o)
      # -fno-strict-aliasing: vectors and scalars share memory
      add_custom_command(
        OUTPUT ${object}
        COMMAND ${clang} -m${generation} -mhvx=${generation} -mhmx -G0 -fpic -O3 -fno-strict-aliasing -Wall -Wno-unused-function ${RIFE_HEXAGON_NAMES} ${flags} -I${qurt} -I${qurt}/qurt
                -I${qurt}/posix -I${out} -c ${source} -o ${object}
        DEPENDS ${source} ${dsp}/net.h ${dsp}/rt.h ${out}/rife_dsp.h
        VERBATIM)
      list(APPEND objects ${object})
    endforeach()
    add_custom_command(
      OUTPUT ${program}
      COMMAND ${clang} -m${generation} -G0 -fpic -shared -Wl,-Bsymbolic -Wl,--wrap=malloc -Wl,--wrap=calloc -Wl,--wrap=free -Wl,--wrap=realloc
              -Wl,--wrap=memalign -Wl,-soname,librife_dsp_${generation}.so ${objects} -lc -o ${program}
      COMMAND ${tools}/hexagon-llvm-objcopy --strip-all --remove-section=.comment ${program} # which has the linker's command, with these folders too
      DEPENDS ${objects}
      VERBATIM)
    list(APPEND programs ${program})
  endforeach()
  add_custom_target(rife_dsp ALL DEPENDS ${programs})
endfunction()
rife_dsp_program()

set_source_files_properties(${CMAKE_BINARY_DIR}/dsp/rife_dsp_stub.c PROPERTIES GENERATED TRUE)
add_library(rife_dsp_call OBJECT ${CMAKE_BINARY_DIR}/dsp/rife_dsp_stub.c)
target_include_directories(rife_dsp_call SYSTEM PRIVATE ${RIFE_HEXAGON_INCLUDES})
target_compile_options(rife_dsp_call PRIVATE ${RIFE_HEXAGON_NAMES})
add_dependencies(rife_dsp_call rife_dsp)

function(rife_uses_hexagon name)
  target_sources(${name} PRIVATE src/engine/vulkan/hexagon/filters.cpp src/engine/vulkan/hexagon/hexagon.cpp src/engine/vulkan/hexagon/network.cpp $<TARGET_OBJECTS:rife_dsp_call>)
  target_include_directories(${name} SYSTEM PRIVATE ${RIFE_HEXAGON_INCLUDES} ${CMAKE_BINARY_DIR}/dsp)
  target_compile_definitions(${name} PUBLIC RIFE_HEXAGON)
  add_dependencies(${name} rife_dsp)
endfunction()
