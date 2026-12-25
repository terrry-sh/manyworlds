cmake_minimum_required(VERSION 3.21)
project(Manyworlds LANGUAGES CXX)

find_package(Qt6 6.2 REQUIRED COMPONENTS Quick QuickControls2 Network)
find_package(PkgConfig REQUIRED)
pkg_check_modules(Ghostty REQUIRED IMPORTED_TARGET libghostty-vt=1.0.1)

set(CMAKE_AUTOMOC ON)
qt_add_executable(manyworlds gui/main.cpp gui/workspace.cpp gui/terminal.cpp gui/filereader.h)
qt_add_resources(manyworlds "interface" PREFIX "/" BASE gui FILES
    gui/Main.qml gui/Box.qml gui/FileBox.qml gui/Sidebar.qml gui/ActionButton.qml gui/Icon.qml gui/Theme.qml)
target_compile_features(manyworlds PRIVATE cxx_std_20)
target_compile_definitions(manyworlds PRIVATE QT_NO_KEYWORDS)
target_link_libraries(manyworlds PRIVATE Qt6::Quick Qt6::QuickControls2 Qt6::Network PkgConfig::Ghostty)
install(TARGETS manyworlds RUNTIME DESTINATION bin)
