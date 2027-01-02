cmake_minimum_required(VERSION 3.21)
project(StackNudge VERSION 2.16.0 LANGUAGES CXX) # x-release-please-version
if(APPLE)
    enable_language(OBJCXX)
    set(CMAKE_OBJCXX_FLAGS "${CMAKE_OBJCXX_FLAGS} -fobjc-arc")
    if(NOT CMAKE_OSX_DEPLOYMENT_TARGET)
        set(CMAKE_OSX_DEPLOYMENT_TARGET 13.0) # the Swift app's
    endif()
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 6.7 REQUIRED COMPONENTS Core Gui Network Qml Quick Test Widgets)
if(UNIX AND NOT APPLE)
    find_package(Qt6 6.7 REQUIRED COMPONENTS DBus)
    find_library(XCB_LIBRARY xcb REQUIRED)
    find_path(XCB_INCLUDE xcb/xcb.h REQUIRED)
endif()
qt_standard_project_setup(REQUIRES 6.7)
if(QT_KNOWN_POLICY_QTP0004)
    qt_policy(SET QTP0004 NEW)
endif()

add_compile_definitions(QT_NO_CAST_TO_ASCII)
if(MSVC)
    add_compile_options(/W4 /utf-8)
else()
    add_compile_options(-Wall -Wextra)
endif()

# No UI and no calls to any one system.
qt_add_library(nudge_core STATIC
    core/agentquestion.cpp core/agentquestion.h
    core/agentsession.cpp core/agentsession.h
    core/config.cpp core/config.h
    core/eventfilter.cpp core/eventfilter.h
    core/eventlog.cpp core/eventlog.h
    core/eventstore.cpp core/eventstore.h
    core/githubfeed.cpp core/githubfeed.h
    core/hookpayload.cpp core/hookpayload.h
    core/hooksetup.cpp core/hooksetup.h
    core/keyactions.cpp core/keyactions.h
    core/kokorovoices.cpp core/kokorovoices.h
    core/logins.cpp core/logins.h
    core/nudgeevent.cpp core/nudgeevent.h
    core/eventserver.cpp core/eventserver.h
    core/outcomes.cpp core/outcomes.h
    core/phrases.cpp core/phrases.h
    core/platform.h
    core/panelplacement.cpp core/panelplacement.h
    core/sessionlaunch.cpp core/sessionlaunch.h
    core/sessionstore.cpp core/sessionstore.h
    core/settingsmodel.cpp core/settingsmodel.h
    core/slack.cpp core/slack.h
    core/update.cpp core/update.h
    core/usage.cpp core/usage.h
    core/usagehistory.cpp core/usagehistory.h
)
target_include_directories(nudge_core PUBLIC core)
target_link_libraries(nudge_core PUBLIC Qt6::Core Qt6::Network)

enable_testing()
qt_add_executable(test_core tests/test_core.cpp)
target_link_libraries(test_core PRIVATE nudge_core Qt6::Test)
add_test(NAME core COMMAND test_core)

# What each system does its own way, behind the same headers in app/.
if(WIN32)
    set(process_sources app/windows/processchain.cpp)
    set(platform_sources
        app/windows/com.h
        app/windows/foreground.cpp
        app/windows/globalhotkey.cpp
        app/windows/idletime.cpp
        app/windows/secretstore.cpp
        app/windows/selectedtext.cpp
        app/windows/speaker.cpp
        app/windows/startup.cpp
        app/windows/taskbar.cpp
        app/windows/terminalfocus.cpp
        app/windows/terminalwindow.cpp
        app/windows/toast.cpp)
    set(process_libraries ntdll shell32)
    set(platform_libraries ole32 oleaut32 uuid sapi winmm advapi32)
else()
    set(platform_includes app/unix)
    set(process_sources app/unix/processchain.cpp app/unix/processtable.h)
    set(platform_sources
        app/unix/loginpath.cpp app/unix/loginpath.h
        app/unix/speaker.cpp
        app/unix/startup.cpp
        app/unix/taskbar.cpp
        app/unix/tmux.cpp app/unix/tmux.h
        app/unix/toast.cpp)
    if(APPLE)
        list(APPEND process_sources app/macos/processtable.cpp app/macos/apppath.h)
        list(APPEND platform_sources
            app/macos/foreground.mm
            app/macos/globalhotkey.cpp
            app/macos/idletime.cpp
            app/macos/secretstore.cpp
            app/macos/selectedtext.mm
            app/macos/terminalfocus.mm
            app/macos/terminalwindow.cpp)
        set(platform_libraries
            "-framework AppKit" "-framework ApplicationServices" "-framework Carbon" "-framework Security")
    else()
        list(APPEND process_sources app/linux/processtable.cpp)
        list(APPEND platform_sources
            app/linux/desktopwindows.cpp app/linux/desktopwindows.h
            app/linux/foreground.cpp
            app/linux/globalhotkey.cpp
            app/linux/idletime.cpp
            app/linux/secretstore.cpp
            app/linux/selectedtext.cpp
            app/linux/terminalfocus.cpp
            app/linux/terminalwindow.cpp)
        list(APPEND platform_includes app/linux ${XCB_INCLUDE})
        set(platform_libraries Qt6::DBus ${XCB_LIBRARY})
    endif()
endif()

qt_add_executable(stack-nudge-hook hook/main.cpp app/processchain.h ${process_sources})
target_include_directories(stack-nudge-hook PRIVATE app ${platform_includes})
target_link_libraries(stack-nudge-hook PRIVATE nudge_core ${process_libraries})

# A library, so that the tests can drive the panel too.
qt_add_library(nudge_app STATIC
    app/foreground.h
    app/githubwatch.cpp app/githubwatch.h
    app/globalhotkey.h
    app/hookinstaller.cpp app/hookinstaller.h
    app/idletime.h
    app/outcomeprobe.cpp app/outcomeprobe.h
    app/panelcontroller.cpp app/panelcontroller.h
    app/processchain.h
    app/runningapp.cpp app/runningapp.h
    app/selectedtext.h
    app/sessionlauncher.cpp app/sessionlauncher.h
    app/sessionscanner.cpp app/sessionscanner.h
    app/secretstore.h
    app/slackclient.cpp app/slackclient.h
    app/slacknotifier.cpp app/slacknotifier.h
    app/speaker.cpp app/speaker.h
    app/startup.h
    app/taskbar.h
    app/terminalfocus.h
    app/terminalwindow.h
    app/toast.h
    app/tokenhistory.cpp app/tokenhistory.h
    app/transcripts.cpp app/transcripts.h
    app/updater.cpp app/updater.h
    app/usageprobe.cpp app/usageprobe.h
    app/voiceengine.cpp app/voiceengine.h
    app/wsl.cpp app/wsl.h
    ${process_sources}
    ${platform_sources}
)
target_include_directories(nudge_app PUBLIC app PRIVATE ${platform_includes})
target_compile_definitions(nudge_app PRIVATE STACKNUDGE_VERSION="${PROJECT_VERSION}")
qt_add_resources(nudge_app icons PREFIX / BASE ../assets FILES ../assets/logo.png)
qt_add_resources(nudge_app phrases PREFIX /phrases BASE ../phrases FILES
    ../phrases/en.sh ../phrases/fr.sh ../phrases/hi.sh ../phrases/it.sh ../phrases/pt.sh)
set_source_files_properties(app/qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_qml_module(nudge_app URI StackNudge QML_FILES
    app/qml/Panel.qml app/qml/TabStrip.qml app/qml/KeyHint.qml app/qml/PanelText.qml
    app/qml/EventRow.qml app/qml/HistoryPane.qml app/qml/SessionsPage.qml app/qml/UsagePage.qml
    app/qml/SettingsPage.qml app/qml/ChoiceMenu.qml app/qml/TokenGraph.qml
    app/qml/OutcomesOverview.qml app/qml/TicketsPage.qml app/qml/PullRequestsPage.qml
    app/qml/PhrasesPage.qml app/qml/Widget.qml app/qml/FilterChips.qml app/qml/Theme.qml)
target_link_libraries(nudge_app PUBLIC
    nudge_core Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Widgets ${process_libraries} ${platform_libraries})

qt_add_executable(stack-nudge app/main.cpp)
target_link_libraries(stack-nudge PRIVATE nudge_app nudge_appplugin)
if(WIN32)
    configure_file(app/app.rc.in app.rc @ONLY)
    configure_file(installer/stack-nudge.iss.in stack-nudge.iss @ONLY)
    target_sources(stack-nudge PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/app.rc)
    set_target_properties(stack-nudge PROPERTIES WIN32_EXECUTABLE TRUE)
elseif(APPLE)
    set(icon ${CMAKE_CURRENT_SOURCE_DIR}/../notifier/Icon.icns)
    set_source_files_properties(${icon} PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
    target_sources(stack-nudge PRIVATE ${icon})
    set_target_properties(stack-nudge PROPERTIES
        MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_INFO_PLIST ${CMAKE_CURRENT_SOURCE_DIR}/app/macos/Info.plist.in
        OUTPUT_NAME StackNudgeQt)
    # Agents run it from inside the app.
    add_dependencies(stack-nudge stack-nudge-hook)
    add_custom_command(TARGET stack-nudge POST_BUILD COMMAND ${CMAKE_COMMAND} -E copy
        $<TARGET_FILE:stack-nudge-hook> $<TARGET_BUNDLE_CONTENT_DIR:stack-nudge>/MacOS/)
endif()

qt_add_executable(test_app tests/test_app.cpp)
target_link_libraries(test_app PRIVATE nudge_app nudge_appplugin Qt6::Test)
if(UNIX)
    target_link_libraries(test_app PRIVATE util)
    target_include_directories(test_app PRIVATE ${platform_includes})
endif()
add_test(NAME app COMMAND test_app)
set_tests_properties(app PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software")

qt_add_executable(test_hook tests/test_hook.cpp)
target_link_libraries(test_hook PRIVATE nudge_core Qt6::Test)
add_test(NAME hook COMMAND test_hook $<TARGET_FILE:stack-nudge-hook>)
