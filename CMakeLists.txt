cmake_minimum_required(VERSION 3.21)
project(Manyworlds LANGUAGES CXX)

find_package(Qt6 6.2 REQUIRED COMPONENTS Quick QuickControls2 Network)
if(APPLE)
    # The Rust dependency already downloads and verifies the matching XCFramework.
    add_library(Ghostty STATIC IMPORTED)
    set_target_properties(Ghostty PROPERTIES
        IMPORTED_LOCATION "${GHOSTTY_MACOS}/libghostty-vt.a"
        INTERFACE_INCLUDE_DIRECTORIES "${GHOSTTY_MACOS}/Headers")
else()
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(Ghostty REQUIRED IMPORTED_TARGET libghostty-vt=1.0.1)
    add_library(Ghostty ALIAS PkgConfig::Ghostty)
endif()

set(CMAKE_AUTOMOC ON)
qt_add_executable(manyworlds gui/main.cpp gui/workspace.cpp gui/terminal.cpp gui/filereader.h
    gui/chatstream.h gui/chatformat.cpp)
qt_add_resources(manyworlds "interface" PREFIX "/" BASE gui FILES
    gui/Main.qml gui/Tiles.js gui/Box.qml gui/FileBox.qml gui/ChatBox.qml gui/Sidebar.qml
    gui/ChatMarkdown.qml gui/ChatCode.qml gui/ToolCard.qml gui/ChatPlan.qml gui/ChatSettings.qml
    gui/CommandPalette.qml gui/ActionButton.qml gui/Icon.qml gui/Theme.qml)
target_compile_features(manyworlds PRIVATE cxx_std_20)
target_compile_definitions(manyworlds PRIVATE QT_NO_KEYWORDS)
target_link_libraries(manyworlds PRIVATE Qt6::Quick Qt6::QuickControls2 Qt6::Network Ghostty)
if(APPLE)
    enable_language(OBJCXX)
    target_sources(manyworlds PRIVATE gui/macos.mm)
    # Rewriting the executable's rpaths at install time invalidates the signed bundle.
    set_target_properties(manyworlds PROPERTIES
        BUILD_WITH_INSTALL_RPATH TRUE
        INSTALL_RPATH_USE_LINK_PATH TRUE
        MACOSX_BUNDLE TRUE OUTPUT_NAME Manyworlds
        MACOSX_BUNDLE_ICON_FILE "Manyworlds.icns"
        MACOSX_BUNDLE_GUI_IDENTIFIER "org.manyworlds.desktop"
        MACOSX_BUNDLE_BUNDLE_NAME "Manyworlds"
        MACOSX_BUNDLE_SHORT_VERSION_STRING "0.1.0"
        MACOSX_BUNDLE_BUNDLE_VERSION "1")
endif()
install(TARGETS manyworlds BUNDLE DESTINATION . RUNTIME DESTINATION bin)
