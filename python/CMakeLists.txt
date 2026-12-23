# Contents of the Python package that is not Python: the library, the default model, the licenses. pyproject.toml calls this
cmake_minimum_required(VERSION 3.21)
project(rife_python LANGUAGES C CXX)
set(RIFE_MODEL ${CMAKE_CURRENT_SOURCE_DIR}/../models/rife-4.25.lite-exits.gguf CACHE FILEPATH "Model file of the package, from the releases of rife.cpp")
if(NOT EXISTS ${RIFE_MODEL})
  message(FATAL_ERROR "There is no ${RIFE_MODEL}: download it from the releases, or set RIFE_MODEL")
endif()
add_subdirectory(.. rife)
set_property(TARGET rife PROPERTY VERSION) # one file, no links to it
set_property(TARGET rife PROPERTY SOVERSION)
install(TARGETS rife LIBRARY DESTINATION . COMPONENT python RUNTIME DESTINATION . COMPONENT python)
install(FILES ${RIFE_MODEL} DESTINATION . RENAME rife-4.25.lite-exits.gguf COMPONENT python)
install(FILES ../LICENSE ../NOTICE DESTINATION . COMPONENT python)
