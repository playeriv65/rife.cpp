# The library for other programs: header, shared library, CMake package (find_package(rifecpp), target rifecpp::rifecpp) and rifecpp.pc for pkg-config. They find each
# other wherever the folder is moved to. Not `rife`: rife-ncnn-vulkan installs a CMake package of that name.
include(GNUInstallDirs)
include(CMakePackageConfigHelpers)
if(PROJECT_VERSION_MAJOR EQUAL 0)
  set(compatible SameMinorVersion)
  set(soversion ${PROJECT_VERSION_MAJOR}.${PROJECT_VERSION_MINOR})
else()
  set(compatible SameMajorVersion)
  set(soversion ${PROJECT_VERSION_MAJOR})
endif()
add_library(rifecpp::rifecpp ALIAS rife)
# No VERSION: the file keeps its name for as long as programs can go on using it
set_target_properties(rife PROPERTIES EXPORT_NAME rifecpp SOVERSION ${soversion} PUBLIC_HEADER include/rife.h)
# <rife.h>, or <rife/rife.h> beside another library with a rife.h, as rife-ncnn-vulkan is
install(TARGETS rife EXPORT rifecpp COMPONENT library PUBLIC_HEADER DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/rife)

set(package ${CMAKE_INSTALL_LIBDIR}/cmake/rifecpp)
install(EXPORT rifecpp FILE rifecppTargets.cmake NAMESPACE rifecpp:: DESTINATION ${package} COMPONENT library)
file(CONFIGURE OUTPUT rifecppConfig.cmake @ONLY CONTENT [[
include("${CMAKE_CURRENT_LIST_DIR}/rifecppTargets.cmake")
if(NOT rifecpp_FIND_QUIETLY)
  message(STATUS "rifecpp: Download the .gguf model separately from https://github.com/playeriv65/rife.cpp/releases/tag/v@PROJECT_VERSION@ and pass its path in rife_options.model at runtime.")
endif()
]])
write_basic_package_version_file(rifecppConfigVersion.cmake COMPATIBILITY ${compatible})
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/rifecppConfig.cmake ${CMAKE_CURRENT_BINARY_DIR}/rifecppConfigVersion.cmake DESTINATION ${package} COMPONENT library)

file(RELATIVE_PATH up ${CMAKE_BINARY_DIR}/${CMAKE_INSTALL_LIBDIR}/pkgconfig ${CMAKE_BINARY_DIR})
file(CONFIGURE OUTPUT rifecpp.pc @ONLY CONTENT [[
prefix=${pcfiledir}/@up@
Name: rifecpp
Description: The frames between two video frames, computed by the network RIFE on a GPU
URL: https://github.com/playeriv65/rife.cpp
Version: @PROJECT_VERSION@
Cflags: -I${prefix}/@CMAKE_INSTALL_INCLUDEDIR@/rife -I${prefix}/@CMAKE_INSTALL_INCLUDEDIR@
Libs: -L${prefix}/@CMAKE_INSTALL_LIBDIR@ -lrife
]])
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/rifecpp.pc DESTINATION ${CMAKE_INSTALL_LIBDIR}/pkgconfig COMPONENT library)
