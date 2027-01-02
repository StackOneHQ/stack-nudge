cmake_minimum_required(VERSION 3.21)
project(StackNudge VERSION 2.16.0 LANGUAGES CXX) # x-release-please-version

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Network Test)
if(WIN32)
    find_package(Qt6 6.5 REQUIRED COMPONENTS Gui Qml Quick Widgets)
endif()
qt_standard_project_setup(REQUIRES 6.5)
if(QT_KNOWN_POLICY_QTP0004)
    qt_policy(SET QTP0004 NEW)
endif()

add_compile_definitions(QT_NO_CAST_TO_ASCII)
if(MSVC)
    add_compile_options(/W4 /utf-8)
else()
    add_compile_options(-Wall -Wextra)
endif()

# Portable: no UI and no Windows calls. CI builds and tests it on macOS and
# Linux too, where the app itself doesn't run yet.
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

if(WIN32)
    qt_add_executable(stack-nudge-hook hook/main.cpp app/processchain.cpp app/processchain.h)
    target_include_directories(stack-nudge-hook PRIVATE app)
    target_link_libraries(stack-nudge-hook PRIVATE nudge_core ntdll shell32)

    # A library, so that the tests can drive the panel too.
    qt_add_library(nudge_app STATIC
        app/com.h
        app/githubwatch.cpp app/githubwatch.h
        app/globalhotkey.cpp app/globalhotkey.h
        app/hookinstaller.cpp app/hookinstaller.h
        app/outcomeprobe.cpp app/outcomeprobe.h
        app/panelcontroller.cpp app/panelcontroller.h
        app/processchain.cpp app/processchain.h
        app/runningapp.cpp app/runningapp.h
        app/selectedtext.cpp app/selectedtext.h
        app/sessionlauncher.cpp app/sessionlauncher.h
        app/sessionscanner.cpp app/sessionscanner.h
        app/secretstore.cpp app/secretstore.h
        app/slackclient.cpp app/slackclient.h
        app/slacknotifier.cpp app/slacknotifier.h
        app/speaker.cpp app/speaker.h
        app/startup.cpp app/startup.h
        app/taskbar.cpp app/taskbar.h
        app/terminalfocus.cpp app/terminalfocus.h
        app/toast.cpp app/toast.h
        app/tokenhistory.cpp app/tokenhistory.h
        app/updater.cpp app/updater.h
        app/usageprobe.cpp app/usageprobe.h
        app/voiceengine.cpp app/voiceengine.h
        app/wsl.cpp app/wsl.h
    )
    target_include_directories(nudge_app PUBLIC app)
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
        nudge_core Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Widgets ole32 oleaut32 uuid sapi winmm ntdll shell32 advapi32)

    configure_file(app/app.rc.in app.rc @ONLY)
    configure_file(installer/stack-nudge.iss.in stack-nudge.iss @ONLY)
    qt_add_executable(stack-nudge WIN32 app/main.cpp ${CMAKE_CURRENT_BINARY_DIR}/app.rc)
    target_link_libraries(stack-nudge PRIVATE nudge_app nudge_appplugin)

    qt_add_executable(test_app tests/test_app.cpp)
    target_link_libraries(test_app PRIVATE nudge_app nudge_appplugin Qt6::Test)
    add_test(NAME app COMMAND test_app)
    set_tests_properties(app PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software")

    qt_add_executable(test_hook tests/test_hook.cpp)
    target_link_libraries(test_hook PRIVATE nudge_core Qt6::Test)
    add_test(NAME hook COMMAND test_hook $<TARGET_FILE:stack-nudge-hook>)
endif()
