# The library for other programs: header, shared library, CMake package (find_package(rife), target rife::rife) and rife.pc for pkg-config. They find each other
# wherever the folder is moved to.
include(GNUInstallDirs)
include(CMakePackageConfigHelpers)
if(PROJECT_VERSION_MAJOR EQUAL 0)
  set(compatible SameMinorVersion)
  set(soversion ${PROJECT_VERSION_MAJOR}.${PROJECT_VERSION_MINOR})
else()
  set(compatible SameMajorVersion)
  set(soversion ${PROJECT_VERSION_MAJOR})
endif()
add_library(rife::rife ALIAS rife)
set_target_properties(rife PROPERTIES VERSION ${PROJECT_VERSION} SOVERSION ${soversion} PUBLIC_HEADER include/rife.h)
# <rife.h>, or <rife/rife.h> beside another library with a rife.h, as rife-ncnn-vulkan is
install(TARGETS rife EXPORT rife COMPONENT library PUBLIC_HEADER DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/rife)

set(package ${CMAKE_INSTALL_LIBDIR}/cmake/rife)
install(EXPORT rife FILE rifeConfig.cmake NAMESPACE rife:: DESTINATION ${package} COMPONENT library)
write_basic_package_version_file(rifeConfigVersion.cmake COMPATIBILITY ${compatible})
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/rifeConfigVersion.cmake DESTINATION ${package} COMPONENT library)

file(RELATIVE_PATH up ${CMAKE_BINARY_DIR}/${CMAKE_INSTALL_LIBDIR}/pkgconfig ${CMAKE_BINARY_DIR})
file(CONFIGURE OUTPUT rife.pc @ONLY CONTENT [[
prefix=${pcfiledir}/@up@
Name: rife
Description: The frames between two video frames, computed by the network RIFE on a GPU
URL: https://github.com/playeriv65/rife.cpp
Version: @PROJECT_VERSION@
Cflags: -I${prefix}/@CMAKE_INSTALL_INCLUDEDIR@/rife -I${prefix}/@CMAKE_INSTALL_INCLUDEDIR@
Libs: -L${prefix}/@CMAKE_INSTALL_LIBDIR@ -lrife
]])
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/rife.pc DESTINATION ${CMAKE_INSTALL_LIBDIR}/pkgconfig COMPONENT library)
