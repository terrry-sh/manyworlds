cmake_minimum_required(VERSION 3.21)
project(Manyworlds LANGUAGES CXX)

find_package(Qt6 6.2 REQUIRED COMPONENTS Widgets Network)
find_package(PkgConfig REQUIRED)
pkg_check_modules(Ghostty REQUIRED IMPORTED_TARGET libghostty-vt=1.0.1)

add_executable(manyworlds gui/main.cpp gui/terminal.cpp)
target_compile_features(manyworlds PRIVATE cxx_std_20)
target_compile_definitions(manyworlds PRIVATE QT_NO_KEYWORDS)
target_link_libraries(manyworlds PRIVATE Qt6::Widgets Qt6::Network PkgConfig::Ghostty)
install(TARGETS manyworlds RUNTIME DESTINATION bin)
