cmake_minimum_required(VERSION 3.16)
project(maplibre_view CXX)

# Platform view plugin for ivi-homescreen with MapLibre Native (GObject binding
# of maplibre-native-ffi). Built directly on the Pi:
#   cmake -S native -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
#     -DIHS_INCLUDE_DIR=<ivi-homescreen>/shared/include \
#     -DIHS_SHARED_LIB=<frontend>/lib/libihs_shared.so.1 \
#     -DMLN_DIR=<dir with include/ and lib/ of the MapLibre packages>

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
add_compile_options(-Wall -Wextra)

if (NOT IHS_INCLUDE_DIR OR NOT IHS_SHARED_LIB OR NOT MLN_DIR)
  message(FATAL_ERROR "IHS_INCLUDE_DIR, IHS_SHARED_LIB and MLN_DIR are required")
endif ()

find_package(PkgConfig REQUIRED)
pkg_check_modules(GLIB REQUIRED IMPORTED_TARGET glib-2.0 gobject-2.0 gio-2.0)
pkg_check_modules(GBM REQUIRED IMPORTED_TARGET gbm)
pkg_check_modules(GL REQUIRED IMPORTED_TARGET egl glesv2)
find_package(Threads REQUIRED)

add_library(maplibre_view SHARED src/maplibre_view.cc)
set_target_properties(maplibre_view PROPERTIES CXX_VISIBILITY_PRESET hidden
                      BUILD_RPATH "$ORIGIN" INSTALL_RPATH "$ORIGIN")
target_include_directories(maplibre_view PRIVATE
                           ${IHS_INCLUDE_DIR}
                           ${MLN_DIR}/include/maplibre-native-ffi-gobject-0)
target_link_libraries(maplibre_view PRIVATE
                      ${IHS_SHARED_LIB}
                      ${MLN_DIR}/lib/libmaplibre-native-ffi-gobject-0.so.0
                      PkgConfig::GLIB PkgConfig::GBM PkgConfig::GL Threads::Threads)
