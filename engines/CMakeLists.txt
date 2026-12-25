cmake_minimum_required(VERSION 4.3)
project(DejaLensEngines LANGUAGES C CXX)
include(FetchContent)

# The app decodes photos itself, through ImageIO.
set(UFORM_WITH_CODECS OFF)
FetchContent_Declare(
    uform
    URL https://github.com/unum-cloud/UForm/archive/21526f75474fb09f25610540217293febeda8587.tar.gz
    EXCLUDE_FROM_ALL SYSTEM
)
FetchContent_Declare(
    usearch
    URL https://github.com/unum-cloud/USearch/archive/7726a1d0ec30fbab5fa2b2a4c7594004ca2c674e.tar.gz
    EXCLUDE_FROM_ALL SYSTEM
)
include_directories(include)
FetchContent_MakeAvailable(uform usearch)

# Both presets assemble the one package that Xcode reads, each adding its own slice to the XCFramework.
set(package_ "${PROJECT_SOURCE_DIR}/package")
set(headers_ "${PROJECT_BINARY_DIR}/headers")
set(archive_ "${PROJECT_BINARY_DIR}/libEngines.a")
add_custom_target(
    engines ALL
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${package_}"
    COMMAND "${CMAKE_COMMAND}" -E copy "${PROJECT_SOURCE_DIR}/Package.swift" "${package_}"
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${uform_SOURCE_DIR}/swift" "${package_}/UForm"
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${usearch_SOURCE_DIR}/swift" "${package_}/USearch"
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${numkong_SOURCE_DIR}/swift" "${package_}/NumKong"
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${uform_SOURCE_DIR}/c" "${usearch_SOURCE_DIR}/c"
            "${numkong_SOURCE_DIR}/c" "${numkong_SOURCE_DIR}/include" "${headers_}"
    COMMAND "${CMAKE_COMMAND}" -E copy "${PROJECT_SOURCE_DIR}/engines.modulemap" "${headers_}/module.modulemap"
    COMMAND libtool -static -o "${archive_}" $<TARGET_FILE:uform_static> $<TARGET_FILE:usearch_static>
    COMMAND "${CMAKE_COMMAND}" -D NUMKONG_SWIFT_MODULE=Engines -D "NUMKONG_SWIFT_ARCHIVE=${archive_}" -D
            "NUMKONG_SWIFT_HEADERS=${headers_}" -D "NUMKONG_SWIFT_DIRECTORY=${package_}" -D
            "NUMKONG_SWIFT_SDK=${SDK}" -D "NUMKONG_SWIFT_ARCHITECTURE=${CMAKE_OSX_ARCHITECTURES}" -P
            "${numkong_SOURCE_DIR}/cmake/numkong_swift_artifact.cmake"
    DEPENDS uform_static usearch_static
    VERBATIM
)
