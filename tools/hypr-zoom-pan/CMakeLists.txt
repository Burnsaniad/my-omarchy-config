cmake_minimum_required(VERSION 3.20)
project(hypr-zoom-pan LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(PkgConfig REQUIRED)
pkg_check_modules(HYPRLAND REQUIRED hyprland)

add_library(hypr-zoom-pan SHARED
    src/main.cpp
)

target_include_directories(hypr-zoom-pan PRIVATE
    ${HYPRLAND_INCLUDE_DIRS}
)

target_compile_options(hypr-zoom-pan PRIVATE
    ${HYPRLAND_CFLAGS_OTHER}
    -O2
    -Wall
    -Wextra
    -Wno-unused-parameter
    -fno-gnu-unique
    -fvisibility=hidden
)

set_target_properties(hypr-zoom-pan PROPERTIES
    PREFIX ""
    OUTPUT_NAME "hypr-zoom-pan"
)

# Extract running/installed Hyprland commit & ABI metadata at build time
set(HYPR_HEADER_COMMIT "")
foreach(_inc IN LISTS HYPRLAND_INCLUDE_DIRS)
    if(EXISTS "${_inc}/hyprland/src/version.h")
        file(READ "${_inc}/hyprland/src/version.h" _ver_hdr)
        if(_ver_hdr MATCHES "#define[ \t]+GIT_COMMIT_HASH[ \t]+\"([^\"]+)\"")
            set(HYPR_HEADER_COMMIT "${CMAKE_MATCH_1}")
            break()
        endif()
    endif()
endforeach()
if(NOT HYPR_HEADER_COMMIT AND EXISTS "/usr/include/hyprland/src/version.h")
    file(READ "/usr/include/hyprland/src/version.h" _ver_hdr)
    if(_ver_hdr MATCHES "#define[ \t]+GIT_COMMIT_HASH[ \t]+\"([^\"]+)\"")
        set(HYPR_HEADER_COMMIT "${CMAKE_MATCH_1}")
    endif()
endif()

file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/commit_hash.txt" "${HYPR_HEADER_COMMIT}\n")

install(TARGETS hypr-zoom-pan
    LIBRARY DESTINATION "$ENV{HOME}/.local/lib/hypr-zoom-pan"
)
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/commit_hash.txt"
    DESTINATION "$ENV{HOME}/.local/lib/hypr-zoom-pan"
)
