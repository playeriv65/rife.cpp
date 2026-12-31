# The Metal engine, which `rife` is built with on Apple's systems (src/engine/metal). Its kernels are compiled here, by Apple's compiler, into one library that is
# embedded: Xcode 26 and later have that compiler as a part of its own, `xcodebuild -downloadComponent MetalToolchain`
enable_language(OBJCXX)
set(CMAKE_OBJCXX_STANDARD 17)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_EXTENSIONS OFF)
set(CMAKE_OBJCXX_VISIBILITY_PRESET hidden)

find_package(Python3 REQUIRED COMPONENTS Interpreter)
# The SDK and the name of the system for Apple's compiler, by the system of CMake
set(iOS iphoneos iphonesimulator ios)
set(tvOS appletvos appletvsimulator tvos)
set(visionOS xros xrsimulator xros)
if(DEFINED ${CMAKE_SYSTEM_NAME})
  list(GET ${CMAKE_SYSTEM_NAME} 0 device)
  list(GET ${CMAKE_SYSTEM_NAME} 1 simulator)
  list(GET ${CMAKE_SYSTEM_NAME} 2 system)
  if(CMAKE_OSX_SYSROOT MATCHES "[Ss]imulator")
    set(sdk --sdk ${simulator} --target air64-apple-${system}${CMAKE_OSX_DEPLOYMENT_TARGET}-simulator)
  else()
    set(sdk --sdk ${device} --target air64-apple-${system}${CMAKE_OSX_DEPLOYMENT_TARGET})
  endif()
elseif(CMAKE_CXX_FLAGS MATCHES "apple-ios([0-9.]+)-macabi") # Mac Catalyst
  set(sdk --sdk macosx --target air64-apple-ios${CMAKE_MATCH_1}-macabi)
else()
  set(sdk --sdk macosx --target air64-apple-macos${CMAKE_OSX_DEPLOYMENT_TARGET})
endif()
set(kernels ${CMAKE_CURRENT_BINARY_DIR}/metal_kernels)
file(GLOB sources CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/src/engine/shaders/*.slang ${PROJECT_SOURCE_DIR}/src/engine/shaders/*.h ${PROJECT_SOURCE_DIR}/src/engine/shaders/kernels.txt
     ${PROJECT_SOURCE_DIR}/src/engine/metal/*.metal ${PROJECT_SOURCE_DIR}/src/engine/metal/*.h ${PROJECT_SOURCE_DIR}/src/engine/metal/kernels.txt)
add_custom_command(
  OUTPUT ${kernels}/kernels.cpp
  COMMAND Python3::Interpreter ${PROJECT_SOURCE_DIR}/src/engine/metal/build.py --slangc ${RIFE_SLANGC} ${sdk} --out ${kernels}
  DEPENDS ${sources} ${PROJECT_SOURCE_DIR}/src/engine/metal/build.py
  COMMENT "Kernels for Metal"
  VERBATIM)
add_library(rife_metal_kernels OBJECT ${kernels}/kernels.cpp)
target_include_directories(rife_metal_kernels PRIVATE src/engine/metal)

# rife_metal(<name> <STATIC or SHARED>)
function(rife_metal name kind)
  rife_library(${name} ${kind} src/engine/metal/metal.mm src/engine/metal/layers.cpp $<TARGET_OBJECTS:rife_metal_kernels> src/engine/vulkan/compiler.cpp
               src/engine/vulkan/engine.cpp src/engine/vulkan/network.cpp src/engine/vulkan/tune.cpp src/engine/vulkan/weights.cpp)
  target_sources(${name} PRIVATE $<TARGET_OBJECTS:rife_cpu>)
  target_compile_definitions(${name} PUBLIC RIFE_METAL)
  set_source_files_properties(src/engine/metal/metal.mm PROPERTIES COMPILE_OPTIONS -fobjc-arc)
  target_link_libraries(${name} PRIVATE "-framework Metal" "-framework Foundation")
  if(CMAKE_SYSTEM_NAME STREQUAL "Darwin")
    target_link_libraries(${name} PRIVATE "-framework IOKit")
  endif()
  rife_uses_vulkan(${name}) # its headers only: the names of types and formats
endfunction()
