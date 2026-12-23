# Readers and writers of picture files for the program: stb (public domain) and libwebp (BSD), as sources
set(RIFE_STB 21866938dc8288aec83f31bb02e655a0d3847cd7)
set(RIFE_WEBP 1.6.0)
rife_download(stb-${RIFE_STB} https://github.com/nothings/stb/archive/${RIFE_STB}.tar.gz 53acae7521c3456309e5ca44a738819040e2c458b1a8e808d2950abbea5e146c stb)
rife_download(libwebp-${RIFE_WEBP} https://github.com/webmproject/libwebp/archive/refs/tags/v${RIFE_WEBP}.tar.gz
              93a852c2b3efafee3723efd4636de855b46f9fe1efddd607e1f42f60fc8f2136 webp)
foreach(part ANIM_UTILS CWEBP DWEBP GIF2WEBP IMG2WEBP VWEBP WEBPINFO LIBWEBPMUX WEBPMUX EXTRAS)
  set(WEBP_BUILD_${part} OFF CACHE BOOL "" FORCE)
endforeach()
add_subdirectory(${webp}/libwebp-${RIFE_WEBP} ${CMAKE_BINARY_DIR}/libwebp EXCLUDE_FROM_ALL)
file(CONFIGURE OUTPUT stb.c CONTENT "#define STB_IMAGE_IMPLEMENTATION
#include <stb_image.h>
#define STB_IMAGE_WRITE_IMPLEMENTATION
#include <stb_image_write.h>
")
add_library(rife_pictures STATIC ${CMAKE_CURRENT_BINARY_DIR}/stb.c)
target_include_directories(rife_pictures SYSTEM PUBLIC ${stb}/stb-${RIFE_STB} ${webp}/libwebp-${RIFE_WEBP}/src)
target_compile_definitions(rife_pictures PUBLIC STBI_NO_STDIO STBI_WRITE_NO_STDIO)
target_link_libraries(rife_pictures PUBLIC webp)
