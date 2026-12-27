cmake_minimum_required(VERSION 3.22.1)
project("bass_android_native")

add_library(termux_pty SHARED termux_pty.cpp)
target_link_libraries(termux_pty log)

if(ANDROID AND ANDROID_ABI STREQUAL "arm64-v8a")
    if(NOT EXISTS "${LLAMA_CPP_SOURCE_DIR}/CMakeLists.txt")
        message(FATAL_ERROR "Pinned llama.cpp source was not prefetched")
    endif()

    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
    set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
    set(GGML_LLAMAFILE OFF CACHE BOOL "" FORCE)
    set(GGML_BACKEND_DL OFF CACHE BOOL "" FORCE)
    set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
    set(GGML_CUDA OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_COMMON OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_APP OFF CACHE BOOL "" FORCE)
    set(LLAMA_OPENSSL OFF CACHE BOOL "" FORCE)
    set(GGML_CPU_ARM_ARCH "armv8-a" CACHE STRING "" FORCE)
    add_subdirectory("${LLAMA_CPP_SOURCE_DIR}" "${CMAKE_CURRENT_BINARY_DIR}/llama" EXCLUDE_FROM_ALL)

    foreach(target llama ggml ggml-base ggml-cpu)
        if(TARGET ${target})
            target_compile_options(${target} PRIVATE -O3)
        endif()
    endforeach()

    add_library(bass_recall SHARED recall/bass_recall.cpp recall/bass_recall_index.cpp)
    target_compile_features(bass_recall PRIVATE cxx_std_17)
    target_compile_options(bass_recall PRIVATE -O3 -fvisibility=hidden -ffunction-sections -fdata-sections)
    target_link_options(bass_recall PRIVATE -Wl,--gc-sections)
    target_link_libraries(bass_recall PRIVATE llama log android)
endif()

# NDK r28 ships an x86_64 ld.lld. Under x86 emulation on an ARM64 Linux
# build host it crashes while linking this library. Let the NDK compiler
# supply its Android sysroot but use the host-native lld for the final link.
if(CMAKE_HOST_SYSTEM_PROCESSOR STREQUAL "aarch64" AND EXISTS "/usr/bin/ld.lld")
    target_link_options(termux_pty PRIVATE "-fuse-ld=/usr/bin/ld.lld")
endif()
