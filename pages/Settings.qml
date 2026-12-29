import QtQuick 6.0
import QtQuick.Controls 6.0
import QtQuick.Layouts 6.0
import QtQuick.Dialogs 6.3
import OpenMotion 1.0

import "../components"

Rectangle {
    id: page1
    width: parent.width
    height: parent.height
    color: "#29292B" // Background color for Page 1
    radius: 20
    opacity: 0.95 // Slight transparency for the content area

    // Minimal device/app info for the Settings overview page
    property string consoleFirmwareVersion: "N/A"
    property string consoleDeviceId: "N/A"
    property string consoleBoardRevId: "N/A"

    // Latest firmware info from remote
    property string consoleLatestFirmware: "N/A"
    property string consoleLatestFirmwareDate: ""
    property var consoleReleasesModel: []
    property int consoleLatestIndex: 0

    // Left sensor latest firmware info
    property string leftLatestFirmware: "N/A"
    property string leftLatestFirmwareDate: ""
    property var leftReleasesModel: []
    property int leftLatestIndex: 0

    // Right sensor latest firmware info
    property string rightLatestFirmware: "N/A"
    property string rightLatestFirmwareDate: ""
    property var rightReleasesModel: []
    property int rightLatestIndex: 0

    property string leftSensorFirmwareVersion: "N/A"
    property string leftSensorDeviceId: "N/A"
    property string rightSensorFirmwareVersion: "N/A"
    property string rightSensorDeviceId: "N/A"

    // Console FPGA firmware versions
    property string taFpgaFirmwareVersion: "N/A"
    property string seedFpgaFirmwareVersion: "N/A"
    property string safetyEeFpgaFirmwareVersion: "N/A"
    property string safetyOptFpgaFirmwareVersion: "N/A"
    property string taFpgaLatestVersion: "N/A"
    property string seedFpgaLatestVersion: "N/A"
    property string safetyFpgaLatestVersion: "N/A"

    // Console firmware update UI state
    property string consoleFwToken: ""
    property string consoleFwSelectedTag: ""
    property string consoleFwFilename: ""
    property string consoleFwStageText: ""
    property int consoleFwPercent: -1
    property string consoleFwMessage: ""
    // Current firmware update target ("console", "left", "right")
    property string fwUpdateTarget: "console"
    // Target used when opening the upload dialog
    property string fwUploadTarget: "console"
    // Pending bootloader install, set by the Install Bootloader buttons
    // and consumed by bootloaderWarningDialog.
    property string blInstallTarget: ""
    property string blInstallTag: ""
    // Set when the pending install came from a browsed file; "" means the
    // install should come from the selected release tag instead. Must be
    // cleared on the tag path or a later tag install would re-flash this file.
    property string blInstallLocalPath: ""
    // Target used when opening the production-image upload dialog
    property string blUploadTarget: ""
    // Pending "update from release folder", set by the folder buttons and
    // consumed by releaseFolderUpdateDialog. rfSummary is what the connector
    // found in the folder, for the operator to read before confirming.
    property string rfTarget: ""
    property string rfFolder: ""
    property string rfSummary: ""
    // fwResultDialog titles for whatever reports through
    // bootloaderInstallFinished: a bootloader install or a release-folder update.
    property string blResultOkTitle: "Bootloader Installed"
    property string blResultFailTitle: "Bootloader Install Failed"
    // Bumped whenever a boot mode is observed, so the Install Bootloader
    // visibility bindings re-evaluate (the backing call is a slot, not a
    // notifying property).
    property int bootModeRevision: 0

    // User configuration values (editable by user)
    property real userTecTrip: 0.00
    property real userOptGain: 0.00
    property real userOptThresh: 0.00
    property real userEEGain: 0.00
    property real userEEThresh: 0.00

    // Busy state while reading user config from device
    property bool userConfigLoading: false

    // FPGA update UI state
    property string fpgaFwUpdateTarget: ""
    property int fpgaFwPercent: -1
    property string fpgaFwMessage: ""
    property string fpgaFwUploadTarget: ""

    function _startFpgaUpdate(target, tag) {
        if (!MOTIONInterface.consoleConnected) {
            fwErrorDialog.message = "Console is not connected."
            fwErrorDialog.open()
            return
        }
        if (!tag || tag === "N/A") {
            fwErrorDialog.message = "No FPGA release is available for update."
            fwErrorDialog.open()
            return
        }
        fpgaFwUpdateTarget = target
        fpgaFwPercent = -1
        fpgaFwMessage = "Starting..."
        MOTIONInterface.beginFpgaFirmwareUpdate(target, tag)
        fpgaProgressDialog.open()
    }

    function _startFpgaFromLocal(target) {
        if (!MOTIONInterface.consoleConnected) {
            fwErrorDialog.message = "Console is not connected."
            fwErrorDialog.open()
            return
        }
        fpgaFwUploadTarget = target
        fpgaJedUploadDialog.open()
    }

    // FileDialog reports its selection as a QUrl or a file:// string depending
    // on the Qt version; the connector needs a native path.
    //
    // fwUploadDialog and fpgaJedUploadDialog each still carry their own copy of
    // this logic. They are deliberately left alone: #83 promised no changes to
    // the application-firmware and FPGA local paths, and those are exactly the
    // paths those two dialogs drive.
    function _localPathFromDialog(dialog) {
        var file = ""
        if (typeof dialog.selectedFiles !== 'undefined' && dialog.selectedFiles && dialog.selectedFiles.length > 0) file = dialog.selectedFiles[0]
        else if (typeof dialog.fileUrls !== 'undefined' && dialog.fileUrls && dialog.fileUrls.length > 0) file = dialog.fileUrls[0]
        else if (typeof dialog.fileUrl !== 'undefined' && dialog.fileUrl) file = dialog.fileUrl
        if (!file) return ""

        if (typeof file !== 'string') {
            if (typeof file.toLocalFile === 'function') file = file.toLocalFile()
            else if (typeof file.toString === 'function') file = file.toString()
            else file = String(file)
        }

        if (typeof file === 'string' && file.indexOf("file://") === 0) {
            file = file.replace(/^file:\/\//, "")
            // Windows paths arrive as /C:/... -- drop the leading slash.
            if (file.length > 0 && file[0] === '/' && file[2] === ':') file = file.substring(1)
        }
        return file
    }

    // Shared by the three lock buttons. An "Upload File..." / empty / N/A tag
    // means the operator wants a local image -- on the factory floor with
    // --no-github that is the only entry the dropdown has.
    function _startBootloaderInstall(target, tag) {
        if (!tag || tag === "" || tag === "N/A" || tag === "Upload File...") {
            blUploadTarget = target
            blUploadDialog.open()
            return
        }
        blInstallTarget = target
        blInstallTag = tag
        blInstallLocalPath = ""
        bootloaderWarningDialog.open()
    }

    // The folder button of a device. The connector picks the device's images
    // out of the folder and checks them; the operator confirms what it found.
    function _startReleaseFolderUpdate(target) {
        rfTarget = target
        releaseFolderDialog.open()
    }

    function _localPathFromUrl(url) {
        var s = url ? url.toString() : ""
        if (s.indexOf("file://") === 0) {
            s = decodeURIComponent(s.replace(/^file:\/\//, ""))
            // Windows paths arrive as /C:/... -- drop the leading slash.
            if (s.length > 2 && s[0] === '/' && s[2] === ':') s = s.substring(1)
        }
        return s
    }

    // "Update from release folder..." -- one per device, next to its lock
    // button. An inline component cannot see this page's ids, so it reports
    // the click and the page starts the flow.
    component ReleaseFolderButton: Rectangle {
        id: rfButton
        property string target: ""
        property bool busy: MOTIONInterface.consoleFirmwareUpdateBusy
        signal activated(string target)
        width: 30
        height: 30
        radius: 15
        color: busy ? "#7F8C8D" : (rfButtonMouseArea.containsMouse ? "#34495E" : "#2C3E50")

        Text {
            text: "📁"
            anchors.centerIn: parent
            font.pixelSize: 14
            color: "white"
        }

        MouseArea {
            id: rfButtonMouseArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: rfButton.busy ? Qt.ArrowCursor : Qt.PointingHandCursor
            onClicked: {
                if (!rfButton.busy)
                    rfButton.activated(rfButton.target)
            }
        }

        ToolTip.visible: rfButtonMouseArea.containsMouse
        ToolTip.text: "Update from release folder — installs or upgrades the bootloader if the device needs it (irreversible)"
        ToolTip.delay: 400
    }

    // Modal dialog styling (firmware update)
    property int modalMaxWidth: 520
    property int modalMinWidth: 420
    property int modalPadding: 18
    property color modalOverlayColor: "#B0000000"   // darker than default to avoid washed-out background
    property color modalBackgroundColor: "#1E1E20"
    property color modalBorderColor: "#3E4E6F"
    property int modalBorderWidth: 2
    property int modalRadius: 12

    function modalWidthFor(parentItem) {
        var w = modalMinWidth
        if (parentItem && parentItem.width)
            w = Math.min(modalMaxWidth, Math.max(modalMinWidth, parentItem.width * 0.85))
        return Math.round(w)
    }

    // Local device-info queries (UART/USB). Cheap and safe to run on every
    // connection change and on the post-connect stabilization tick.
    function refreshConsoleInfo() {
        if (MOTIONInterface.consoleConnected)
            MOTIONInterface.queryConsoleInfo()
    }

    function refreshFpgaInfo() {
        if (MOTIONInterface.consoleConnected)
            MOTIONInterface.queryFpgaVersions()
    }

    function refreshSensorInfo(target) {
        if (target === "left" && MOTIONInterface.leftSensorConnected)
            MOTIONInterface.querySensorInfo(target)
        if (target === "right" && MOTIONInterface.rightSensorConnected)
            MOTIONInterface.querySensorInfo(target)
    }

    // GitHub "latest release" lookups. Each hits the unauthenticated GitHub API
    // (rate-limited to ~60 req/hr), so these run ONLY when the page is opened
    // and when the user clicks a Refresh button — never on connection
    // changes or status polling.
    function refreshConsoleLatest() {
        if (MOTIONInterface.consoleConnected)
            MOTIONInterface.queryConsoleLatestVersionInfo()
    }

    function refreshFpgaLatest() {
        if (MOTIONInterface.consoleConnected)
            MOTIONInterface.queryConsoleLatestFpgaVersionInfo()
    }

    function refreshSensorLatest(target) {
        if (target === "left" && MOTIONInterface.leftSensorConnected)
            MOTIONInterface.querySensorLatestVersionInfo(target)
        if (target === "right" && MOTIONInterface.rightSensorConnected)
            MOTIONInterface.querySensorLatestVersionInfo(target)
    }

    Connections {
        target: MOTIONInterface

        function _clearConsoleInfo() {
            consoleFirmwareVersion = "N/A"
            consoleDeviceId = "N/A"
            consoleBoardRevId = "N/A"
            taFpgaFirmwareVersion = "N/A"
            seedFpgaFirmwareVersion = "N/A"
            safetyEeFpgaFirmwareVersion = "N/A"
            safetyOptFpgaFirmwareVersion = "N/A"
            taFpgaLatestVersion = "N/A"
            seedFpgaLatestVersion = "N/A"
            safetyFpgaLatestVersion = "N/A"
        }

        function _clearLeftSensorInfo() {
            leftSensorFirmwareVersion = "N/A"
            leftSensorDeviceId = "N/A"
        }

        function _clearRightSensorInfo() {
            rightSensorFirmwareVersion = "N/A"
            rightSensorDeviceId = "N/A"
        }

        // Mirrors Sensor.qml/Console.qml behavior: on any connection change, clear disconnected
        // fields immediately and query device info for connected modules.
        function onConnectionStatusChanged() {
            if (!MOTIONInterface.consoleConnected) {
                _clearConsoleInfo()
                userConfigLoading = false
            }
            if (!MOTIONInterface.leftSensorConnected)
                _clearLeftSensorInfo()
            if (!MOTIONInterface.rightSensorConnected)
                _clearRightSensorInfo()

            if (MOTIONInterface.consoleConnected || MOTIONInterface.leftSensorConnected || MOTIONInterface.rightSensorConnected) {
                if (MOTIONInterface.consoleConnected)
                    userConfigLoading = true
                // Device-info refresh only — leave queryLatestOnTick false so
                // connection changes/reconnects don't re-hit the GitHub API.
                settingsInfoTimer.restart()
            } else {
                settingsInfoTimer.stop()
            }
        }

        function onConsoleDeviceInfoReceived(fwVersion, devId, boardId) {
            consoleFirmwareVersion = fwVersion
            consoleDeviceId = devId
            consoleBoardRevId = boardId
        }

        function onLatestVersionInfoReceived(info) {
            if (!info) return
            // Expecting structure: { latest: { tag_name, published_at }, releases: { tag: { published_at, prerelease } }}
            try {
                if (info.latest && info.latest.tag_name) {
                    consoleLatestFirmware = info.latest.tag_name
                    consoleLatestFirmwareDate = info.latest.published_at || ""
                } else {
                    consoleLatestFirmware = "N/A"
                    consoleLatestFirmwareDate = ""
                }

                var names = []
                for (var k in info.releases) {
                    names.push(k)
                }
                // Sort by published_at descending
                names.sort(function(a,b){
                    var da = new Date(info.releases[a].published_at).getTime()
                    var db = new Date(info.releases[b].published_at).getTime()
                    return db - da
                })
                consoleReleasesModel = names
                var idx = consoleReleasesModel.indexOf(consoleLatestFirmware)
                consoleLatestIndex = idx >= 0 ? idx : 0
            } catch (e) {
                console.log('Error parsing latest version info', e)
            }
        }

        function onFpgaVersionsReceived(versions) {
            if (!versions) return

            taFpgaFirmwareVersion = versions["TA"] || "N/A"
            seedFpgaFirmwareVersion = versions["Seed"] || "N/A"
            safetyEeFpgaFirmwareVersion = versions["SafetyEE"] || "N/A"
            safetyOptFpgaFirmwareVersion = versions["SafetyOPT"] || "N/A"
        }

        function onLatestFpgaVersionInfoReceived(info) {
            if (!info) return

            try {
                taFpgaLatestVersion = (info["TA"] && info["TA"]["tag_name"]) ? info["TA"]["tag_name"] : "N/A"
                seedFpgaLatestVersion = (info["SEED"] && info["SEED"]["tag_name"]) ? info["SEED"]["tag_name"] : "N/A"
                safetyFpgaLatestVersion = (info["SAFETY"] && info["SAFETY"]["tag_name"]) ? info["SAFETY"]["tag_name"] : "N/A"
            } catch (e) {
                console.log('Error parsing latest FPGA version info', e)
                taFpgaLatestVersion = "N/A"
                seedFpgaLatestVersion = "N/A"
                safetyFpgaLatestVersion = "N/A"
            }
        }

        function onLatestSensorVersionInfoReceived(target, info) {
            if (!info) return
            try {
                var names = []
                for (var k in info.releases) {
                    names.push(k)
                }
                names.sort(function(a,b){
                    var da = new Date(info.releases[a].published_at).getTime()
                    var db = new Date(info.releases[b].published_at).getTime()
                    return db - da
                })

                if (target === "left") {
                    if (info.latest && info.latest.tag_name) {
                        leftLatestFirmware = info.latest.tag_name
                        leftLatestFirmwareDate = info.latest.published_at || ""
                    } else {
                        leftLatestFirmware = "N/A"
                        leftLatestFirmwareDate = ""
                    }
                    leftReleasesModel = names
                    var idxL = leftReleasesModel.indexOf(leftLatestFirmware)
                    leftLatestIndex = idxL >= 0 ? idxL : 0
                } else if (target === "right") {
                    if (info.latest && info.latest.tag_name) {
                        rightLatestFirmware = info.latest.tag_name
                        rightLatestFirmwareDate = info.latest.published_at || ""
                    } else {
                        rightLatestFirmware = "N/A"
                        rightLatestFirmwareDate = ""
                    }
                    rightReleasesModel = names
                    var idxR = rightReleasesModel.indexOf(rightLatestFirmware)
                    rightLatestIndex = idxR >= 0 ? idxR : 0
                }
            } catch (e) {
                console.log('Error parsing sensor latest version info', e)
            }
        }

        // Newer signal (preferred): includes target so Settings can show both L/R.
        function onSensorDeviceInfoReceivedEx(target, fwVersion, devId) {
            if (target === "left") {
                leftSensorFirmwareVersion = fwVersion
                leftSensorDeviceId = devId
            } else if (target === "right") {
                rightSensorFirmwareVersion = fwVersion
                rightSensorDeviceId = devId
            }
        }

        function onConsoleFirmwareUpdateProgress(target, stage, percent, message) {
            fwUpdateTarget = target
            if (stage === "download")
                consoleFwStageText = "Downloading firmware"
            else if (stage === "flash")
                consoleFwStageText = "Updating firmware"
            else
                consoleFwStageText = "Working"

            consoleFwPercent = percent
            consoleFwMessage = message
            if (!fwProgressDialog.opened)
                fwProgressDialog.open()
        }

        function onConsoleFirmwareDownloadReady(token, tag, filename, target) {
            fwUpdateTarget = target
            consoleFwToken = token
            consoleFwSelectedTag = tag
            consoleFwFilename = filename
            fwProgressDialog.close()
            fwConfirmDialog.open()
        }

        function onConsoleFirmwareUpdateFinished(target, success, message) {
            fwUpdateTarget = target
            fwProgressDialog.close()
            consoleFwToken = ""
            fwResultDialog.title = success ? "Firmware Update Complete" : "Firmware Update Failed"
            var prefix = (target === "console") ? "Console: " : (target === "left") ? "Left sensor: " : "Right sensor: "
            fwResultDialog.message = prefix + message
            fwResultDialog.open()
        }

        function onBootloaderInstallFinished(target, success, message) {
            fwUpdateTarget = target
            fwProgressDialog.close()
            fwResultDialog.title = success ? blResultOkTitle : blResultFailTitle
            var prefix = (target === "console") ? "Console: " : (target === "left") ? "Left sensor: " : "Right sensor: "
            fwResultDialog.message = prefix + message
            fwResultDialog.open()
        }

        function onDeviceBootModeChanged(target, label) {
            // Refresh the Install Bootloader buttons: each button's `locked`
            // binding calls MOTIONInterface.deviceBootMode(), a plain slot,
            // so it needs a nudge to re-evaluate.
            bootModeRevision += 1
        }

        function onConsoleFirmwareUpdateError(target, message) {
            fwUpdateTarget = target
            fwProgressDialog.close()
            fwErrorDialog.message = message
            fwErrorDialog.open()
            consoleFwToken = ""
        }

        function onFpgaFirmwareUpdateProgress(target, percent, message) {
            fpgaFwUpdateTarget = target
            fpgaFwPercent = percent
            fpgaFwMessage = message
            if (!fpgaProgressDialog.opened)
                fpgaProgressDialog.open()
        }

        function onFpgaFirmwareUpdateFinished(target, success, message) {
            fpgaProgressDialog.close()
            fpgaFwUpdateTarget = target
            fpgaFwMessage = ""
            if (success) {
                fwResultDialog.title = "FPGA Update Complete"
                fwResultDialog.message = message
                fwResultDialog.open()
                // Refresh current versions after successful reprogramming.
                MOTIONInterface.queryFpgaVersions()
            }
        }

        function onFpgaFirmwareUpdateError(target, message) {
            fpgaProgressDialog.close()
            fpgaFwUpdateTarget = target
            fwErrorDialog.message = message
            fwErrorDialog.open()
        }

        function onGithubRateLimitExceeded(message) {
            if (!fwErrorDialog.opened) {
                fwErrorDialog.message = message
                fwErrorDialog.open()
            }
        }

        function onUserConfigLoaded(tecTrip, optGain, optThresh, eeGain, eeThresh) {
            userConfigLoading = false
            // text is populated via onUserConfigJsonReceived which fires at the same time
        }

        function onUserConfigJsonReceived(jsonText) {
            userConfigJsonArea.text = jsonText
            jsonStatus.text = "Loaded"
        }

        function onUserConfigError(message) {
            userConfigLoading = false
            jsonStatus.text = message || "Error"
        }
    }

    // Small delay after connect to let the device stabilize (matches pattern in other pages)
    Timer {
        id: settingsInfoTimer
        interval: 1500
        repeat: false
        // Set true only when the page is first shown, so the post-settle tick
        // also pulls the GitHub latest-release info once. Connection-change
        // restarts leave it false, so reconnects don't re-hit GitHub.
        property bool queryLatestOnTick: false
        onTriggered: {
            refreshConsoleInfo()
            refreshFpgaInfo()
            refreshSensorInfo("left")
            refreshSensorInfo("right")
            if (queryLatestOnTick) {
                refreshConsoleLatest()
                refreshFpgaLatest()
                refreshSensorLatest("left")
                refreshSensorLatest("right")
                queryLatestOnTick = false
            }
            if (MOTIONInterface.consoleConnected)
                MOTIONInterface.readUserConfig()
        }
    }

    Component.onCompleted: {
        // Populate immediately if user navigates here while already connected
        if (MOTIONInterface.consoleConnected || MOTIONInterface.leftSensorConnected || MOTIONInterface.rightSensorConnected) {
            if (MOTIONInterface.consoleConnected)
                userConfigLoading = true
            // One-time GitHub pull when the firmware page opens.
            settingsInfoTimer.queryLatestOnTick = true
            settingsInfoTimer.start()
        }
    }

    Dialog {
        id: fwErrorDialog
        parent: contentArea
        modal: true
        title: "Firmware Update"
        standardButtons: Dialog.NoButton
        property string message: ""
        closePolicy: Popup.NoAutoClose
        footer: null

        width: modalWidthFor(parent)
        x: Math.round((parent.width - width) / 2)
        y: Math.round((parent.height - height) / 2)
        padding: modalPadding

        Overlay.modal: Rectangle { color: modalOverlayColor }

        header: Item {
            implicitHeight: 46

            Rectangle {
                id: fwErrorHeaderBg
                anchors.fill: parent
                anchors.margins: modalBorderWidth
                color: "#3A3F4B"
                radius: modalRadius
            }

            // Square off the bottom edge so only the top corners are rounded
            Rectangle {
                anchors.left: fwErrorHeaderBg.left
                anchors.right: fwErrorHeaderBg.right
                anchors.bottom: fwErrorHeaderBg.bottom
                height: modalRadius
                color: fwErrorHeaderBg.color
            }

            Text {
                text: fwErrorDialog.title
                anchors.left: parent.left
                anchors.leftMargin: modalPadding
                anchors.verticalCenter: parent.verticalCenter
                color: "white"
                font.pixelSize: 18
                font.weight: Font.Medium
                horizontalAlignment: Text.AlignLeft
                verticalAlignment: Text.AlignVCenter
            }
        }

        background: Rectangle {
            color: modalBackgroundColor
            radius: modalRadius
            border.color: modalBorderColor
            border.width: modalBorderWidth
        }

        contentItem: ColumnLayout {
            spacing: 12
            width: fwErrorDialog.width - fwErrorDialog.leftPadding - fwErrorDialog.rightPadding

            Text {
                text: fwErrorDialog.message
                color: "white"
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Item { Layout.fillWidth: true }

                Button {
                    text: "OK"
                    Layout.preferredWidth: 110
                    Layout.preferredHeight: 40
                    hoverEnabled: true

                    onClicked: fwErrorDialog.close()

                    contentItem: Text {
                        text: parent.text
                        color: parent.enabled ? "#BDC3C7" : "#7F8C8D"
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }

                    background: Rectangle {
                        color: parent.hovered ? "#4A90E2" : "#3A3F4B"
                        border.color: parent.hovered ? "#FFFFFF" : "#BDC3C7"
                        radius: 6
                    }
                }
            }
        }
    }

    FileDialog {
        id: fwUploadDialog
        title: "Select firmware file"
        nameFilters: ["Firmware binaries (*.bin)"]
        onAccepted: {
            var file = ""
            // Try several possible properties depending on Qt version
            if (typeof selectedFiles !== 'undefined' && selectedFiles && selectedFiles.length > 0) file = selectedFiles[0]
            else if (typeof fileUrls !== 'undefined' && fileUrls && fileUrls.length > 0) file = fileUrls[0]
            else if (typeof fileUrl !== 'undefined' && fileUrl) file = fileUrl
            else if (typeof file !== 'undefined' && file) file = file
            if (!file) return

            // Ensure we have a string (selectedFiles/fileUrls may yield QUrl or other object)
            if (file && typeof file !== 'string') {
                if (typeof file.toLocalFile === 'function') {
                    file = file.toLocalFile()
                } else if (typeof file.toString === 'function') {
                    file = file.toString()
                } else {
                    file = String(file)
                }
            }

            // If it's a file:// URL, strip the scheme
            if (typeof file === 'string' && file.indexOf("file://") === 0) {
                // Remove file:// or file:/// prefix
                file = file.replace(/^file:\/\//, "")
                // On Windows paths may start with /C:/, remove leading slash
                if (file.length > 0 && file[0] === '/' && file[2] === ':') file = file.substring(1)
            }

            // Normalize filename
            var idx = file.lastIndexOf("/")
            if (idx < 0) idx = file.lastIndexOf("\\\\")
            var fname = idx >= 0 ? file.substring(idx + 1) : file

            // Pass the local path to the connector (QML provides native path in selectedFiles/fileUrls)
            // No download step for local files — beginDeviceFirmwareFromLocal emits
            // consoleFirmwareDownloadReady synchronously, which opens fwConfirmDialog directly.
            consoleFwPercent = -1
            consoleFwMessage = ""
            consoleFwStageText = ""
            MOTIONInterface.beginDeviceFirmwareFromLocal(fwUploadTarget, file)
        }
    }

    FileDialog {
        id: fpgaJedUploadDialog
        title: "Select FPGA .jed file"
        nameFilters: ["FPGA firmware files (*.jed)"]
        onAccepted: {
            var file = ""
            if (typeof selectedFiles !== 'undefined' && selectedFiles && selectedFiles.length > 0) file = selectedFiles[0]
            else if (typeof fileUrls !== 'undefined' && fileUrls && fileUrls.length > 0) file = fileUrls[0]
            else if (typeof fileUrl !== 'undefined' && fileUrl) file = fileUrl
            if (!file) return

            if (file && typeof file !== 'string') {
                if (typeof file.toLocalFile === 'function') file = file.toLocalFile()
                else if (typeof file.toString === 'function') file = file.toString()
                else file = String(file)
            }

            if (typeof file === 'string' && file.indexOf("file://") === 0) {
                file = file.replace(/^file:\/\//, "")
                if (file.length > 0 && file[0] === '/' && file[2] === ':') file = file.substring(1)
            }

            fpgaFwPercent = -1
            fpgaFwMessage = ""
            MOTIONInterface.beginFpgaFirmwareFromLocal(fpgaFwUploadTarget, file)
            fpgaProgressDialog.open()
        }
    }

    FileDialog {
        id: blUploadDialog
        title: "Select production firmware image"
        nameFilters: ["Production images (*.bin)"]
        onAccepted: {
            var file = _localPathFromDialog(blUploadDialog)
            if (!file) return

            // Reject a wrong-device or non-production image here, before the
            // irreversible-install confirmation is shown.
            var err = MOTIONInterface.validateProductionImage(blUploadTarget, file)
            if (err !== "") {
                fwErrorDialog.message = err
                fwErrorDialog.open()
                return
            }

            var idx = file.lastIndexOf("/")
            if (idx < 0) idx = file.lastIndexOf("\\")
            var fname = idx >= 0 ? file.substring(idx + 1) : file

            blInstallTarget = blUploadTarget
            // The confirmation reads "Install the bootloader from <this>?", so
            // show the filename where a release tag would normally go.
            blInstallTag = fname
            blInstallLocalPath = file
            bootloaderWarningDialog.open()
        }
    }

    FolderDialog {
        id: releaseFolderDialog
        title: "Select the firmware release folder"
        onAccepted: {
            var folder = _localPathFromUrl(releaseFolderDialog.selectedFolder)
            if (!folder) return

            // Pick and verify the images here, before the confirmation is
            // shown: a wrong-device or damaged image is refused now.
            var plan = JSON.parse(MOTIONInterface.describeReleaseFolder(rfTarget, folder))
            if (plan.error !== "") {
                fwErrorDialog.message = plan.error
                fwErrorDialog.open()
                return
            }
            rfFolder = folder
            rfSummary = plan.summary
            releaseFolderUpdateDialog.open()
        }
    }

    Dialog {
        id: fwResultDialog
        parent: contentArea
        modal: true
        title: "Firmware Update"
        standardButtons: Dialog.NoButton
        property string message: ""
        closePolicy: Popup.NoAutoClose
        footer: null

        width: modalWidthFor(parent)
        x: Math.round((parent.width - width) / 2)
        y: Math.round((parent.height - height) / 2)
        padding: modalPadding

        Overlay.modal: Rectangle { color: modalOverlayColor }

        header: Item {
            implicitHeight: 46

            Rectangle {
                id: fwResultHeaderBg
                anchors.fill: parent
                anchors.margins: modalBorderWidth
                color: "#3A3F4B"
                radius: modalRadius
            }

            Rectangle {
                anchors.left: fwResultHeaderBg.left
                anchors.right: fwResultHeaderBg.right
                anchors.bottom: fwResultHeaderBg.bottom
                height: modalRadius
                color: fwResultHeaderBg.color
            }

            Text {
                text: fwResultDialog.title
                anchors.left: parent.left
                anchors.leftMargin: modalPadding
                anchors.verticalCenter: parent.verticalCenter
                color: "white"
                font.pixelSize: 18
                font.weight: Font.Medium
                horizontalAlignment: Text.AlignLeft
                verticalAlignment: Text.AlignVCenter
            }
        }

        background: Rectangle {
            color: modalBackgroundColor
            radius: modalRadius
            border.color: modalBorderColor
            border.width: modalBorderWidth
        }

        contentItem: ColumnLayout {
            spacing: 12
            width: fwResultDialog.width - fwResultDialog.leftPadding - fwResultDialog.rightPadding

            Text {
                text: fwResultDialog.message
                color: "white"
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Item { Layout.fillWidth: true }

                Button {
                    text: "OK"
                    Layout.preferredWidth: 110
                    Layout.preferredHeight: 40
                    hoverEnabled: true

                    onClicked: fwResultDialog.close()

                    contentItem: Text {
                        text: parent.text
                        color: parent.enabled ? "#BDC3C7" : "#7F8C8D"
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }

                    background: Rectangle {
                        color: parent.hovered ? "#4A90E2" : "#3A3F4B"
                        border.color: parent.hovered ? "#FFFFFF" : "#BDC3C7"
                        radius: 6
                    }
                }
            }
        }
    }

    Dialog {
        id: fwConfirmDialog
        parent: contentArea
        modal: true
        title: "Confirm Firmware Update"
        standardButtons: Dialog.NoButton
        closePolicy: Popup.NoAutoClose
        footer: null

        width: modalWidthFor(parent)
        x: Math.round((parent.width - width) / 2)
        y: Math.round((parent.height - height) / 2)
        padding: modalPadding

        Overlay.modal: Rectangle { color: modalOverlayColor }

        header: Item {
            implicitHeight: 46

            Rectangle {
                id: fwConfirmHeaderBg
                anchors.fill: parent
                anchors.margins: modalBorderWidth
                color: "#3A3F4B"
                radius: modalRadius
            }

            Rectangle {
                anchors.left: fwConfirmHeaderBg.left
                anchors.right: fwConfirmHeaderBg.right
                anchors.bottom: fwConfirmHeaderBg.bottom
                height: modalRadius
                color: fwConfirmHeaderBg.color
            }

            Text {
                text: fwConfirmDialog.title
                anchors.left: parent.left
                anchors.leftMargin: modalPadding
                anchors.verticalCenter: parent.verticalCenter
                color: "white"
                font.pixelSize: 18
                font.weight: Font.Medium
                horizontalAlignment: Text.AlignLeft
                verticalAlignment: Text.AlignVCenter
            }
        }

        background: Rectangle {
            color: modalBackgroundColor
            radius: modalRadius
            border.color: modalBorderColor
            border.width: modalBorderWidth
        }

        contentItem: ColumnLayout {
            spacing: 10
            width: fwConfirmDialog.width - fwConfirmDialog.leftPadding - fwConfirmDialog.rightPadding

            Text {
                text: {
                    var label = (fwUpdateTarget === "console") ? "console" : (fwUpdateTarget === "left") ? "left sensor" : "right sensor"
                    return "Update " + label + " firmware to " + consoleFwSelectedTag + "?"
                }
                color: "white"
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }

            Text {
                text: "File: " + consoleFwFilename + "\nThe console will reboot into DFU mode and be re-flashed."
                color: "#BDC3C7"
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Item { Layout.fillWidth: true }

                Button {
                    text: "Cancel"
                    Layout.preferredWidth: 110
                    Layout.preferredHeight: 40
                    hoverEnabled: true

                    onClicked: {
                        fwConfirmDialog.close()
                        MOTIONInterface.cancelConsoleFirmwareUpdate(consoleFwToken)
                        consoleFwToken = ""
                    }

                    contentItem: Text {
                        text: parent.text
                        color: parent.enabled ? "#BDC3C7" : "#7F8C8D"
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }

                    background: Rectangle {
                        color: parent.hovered ? "#4A90E2" : "#3A3F4B"
                        border.color: parent.hovered ? "#FFFFFF" : "#BDC3C7"
                        radius: 6
                    }
                }

                Button {
                    text: "OK"
                    Layout.preferredWidth: 110
                    Layout.preferredHeight: 40
                    hoverEnabled: true
                    enabled: consoleFwToken !== ""

                    onClicked: {
                        fwConfirmDialog.close()
                        fwProgressDialog.open()
                        MOTIONInterface.startConsoleFirmwareUpdate(consoleFwToken)
                    }

                    contentItem: Text {
                        text: parent.text
                        color: parent.enabled ? "#BDC3C7" : "#7F8C8D"
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }

                    background: Rectangle {
                        color: parent.hovered ? "#4A90E2" : "#3A3F4B"
                        border.color: parent.hovered ? "#FFFFFF" : "#BDC3C7"
                        radius: 6
                    }
                }
            }
        }
    }

    Dialog {
        id: fwProgressDialog
        parent: contentArea
        modal: true
        title: "Firmware Update"
        standardButtons: Dialog.NoButton
        closePolicy: Popup.NoAutoClose
        footer: null

        width: modalWidthFor(parent)
        x: Math.round((parent.width - width) / 2)
        y: Math.round((parent.height - height) / 2)
        padding: modalPadding

        Overlay.modal: Rectangle { color: modalOverlayColor }

        header: Item {
            implicitHeight: 46

            Rectangle {
                id: fwProgressHeaderBg
                anchors.fill: parent
                anchors.margins: modalBorderWidth
                color: "#3A3F4B"
                radius: modalRadius
            }

            Rectangle {
                anchors.left: fwProgressHeaderBg.left
                anchors.right: fwProgressHeaderBg.right
                anchors.bottom: fwProgressHeaderBg.bottom
                height: modalRadius
                color: fwProgressHeaderBg.color
            }

            Text {
                text: fwProgressDialog.title
                anchors.left: parent.left
                anchors.leftMargin: modalPadding
                anchors.verticalCenter: parent.verticalCenter
                color: "white"
                font.pixelSize: 18
                font.weight: Font.Medium
                horizontalAlignment: Text.AlignLeft
                verticalAlignment: Text.AlignVCenter
            }
        }

        background: Rectangle {
            color: modalBackgroundColor
            radius: modalRadius
            border.color: modalBorderColor
            border.width: modalBorderWidth
        }

        contentItem: ColumnLayout {
            spacing: 12
            width: fwProgressDialog.width - fwProgressDialog.leftPadding - fwProgressDialog.rightPadding

            Text {
                text: consoleFwStageText
                color: "white"
                font.pixelSize: 16
                Layout.fillWidth: true
            }

            ProgressBar {
                Layout.fillWidth: true
                from: 0
                to: 1
                indeterminate: consoleFwPercent < 0
                value: consoleFwPercent < 0 ? 0 : (consoleFwPercent / 100.0)
            }

            Text {
                text: consoleFwMessage
                color: "#BDC3C7"
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
        }
    }

    Dialog {
        id: fpgaProgressDialog
        parent: contentArea
        modal: true
        title: "FPGA Update"
        standardButtons: Dialog.NoButton
        closePolicy: Popup.NoAutoClose
        footer: null

        width: modalWidthFor(parent)
        x: Math.round((parent.width - width) / 2)
        y: Math.round((parent.height - height) / 2)
        padding: modalPadding

        Overlay.modal: Rectangle { color: modalOverlayColor }

        header: Item {
            implicitHeight: 46

            Rectangle {
                id: fpgaProgressHeaderBg
                anchors.fill: parent
                anchors.margins: modalBorderWidth
                color: "#3A3F4B"
                radius: modalRadius
            }

            Rectangle {
                anchors.left: fpgaProgressHeaderBg.left
                anchors.right: fpgaProgressHeaderBg.right
                anchors.bottom: fpgaProgressHeaderBg.bottom
                height: modalRadius
                color: fpgaProgressHeaderBg.color
            }

            Text {
                text: fpgaProgressDialog.title + (fpgaFwUpdateTarget ? " (" + fpgaFwUpdateTarget + ")" : "")
                anchors.left: parent.left
                anchors.leftMargin: modalPadding
                anchors.verticalCenter: parent.verticalCenter
                color: "white"
                font.pixelSize: 18
                font.weight: Font.Medium
                horizontalAlignment: Text.AlignLeft
                verticalAlignment: Text.AlignVCenter
            }
        }

        background: Rectangle {
            color: modalBackgroundColor
            radius: modalRadius
            border.color: modalBorderColor
            border.width: modalBorderWidth
        }

        contentItem: ColumnLayout {
            spacing: 12
            width: fpgaProgressDialog.width - fpgaProgressDialog.leftPadding - fpgaProgressDialog.rightPadding

            Text {
                text: "Programming FPGA"
                color: "white"
                font.pixelSize: 16
                Layout.fillWidth: true
            }

            ProgressBar {
                Layout.fillWidth: true
                from: 0
                to: 1
                indeterminate: fpgaFwPercent < 0
                value: fpgaFwPercent < 0 ? 0 : (fpgaFwPercent / 100.0)
            }

            Text {
                text: fpgaFwMessage
                color: "#BDC3C7"
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 15

        // Remaining content area (split into App Info top, Modules bottom)
        Item {
            id: contentArea
            Layout.fillWidth: true
            Layout.fillHeight: true

            RowLayout {
                id: appRow
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: parent.height * 0.33
                spacing: 16

                Rectangle {
                    id: appInfoContainer
                    Layout.preferredWidth: appRow.width / 3
                    Layout.fillWidth: false
                    Layout.fillHeight: true
                    color: "#1E1E20"
                    radius: 10
                    border.color: "#3E4E6F"
                    border.width: 2

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 10

                        Text {
                            text: "Application"
                            color: "#BDC3C7"
                            font.pixelSize: 16
                            font.bold: true
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 2
                            columnSpacing: 10
                            rowSpacing: 6

                            Text { text: "App Version:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                            Text { text: "" + appVersion; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                            Text { text: "SDK Version:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                            Text { text: "" + MOTIONInterface.get_sdk_version(); color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                            Text { text: "System State:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                            Text {
                                text: {
                                    const c = MOTIONInterface.consoleConnected
                                    const l = MOTIONInterface.leftSensorConnected
                                    const r = MOTIONInterface.rightSensorConnected
                                    if (c && l && r) return "Connected"
                                    if (!c && !l && !r) return "Disconnected"
                                    return "Partially Connected"
                                }
                                color: "#BDC3C7"
                                font.pixelSize: 14
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                    }
                }

                Rectangle {
                    id: userConfigContainer
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    color: "#1E1E20"
                    radius: 10
                    border.color: "#3E4E6F"
                    border.width: 2

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 8

                        // Header row: title + status label
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                text: "User Configuration"
                                color: "#BDC3C7"
                                font.pixelSize: 16
                                font.bold: true
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                id: jsonStatus
                                text: ""
                                color: "#BDC3C7"
                                font.pixelSize: 12
                                verticalAlignment: Text.AlignVCenter
                            }
                        }

                        // Scrollable JSON editor
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            color: "#141416"
                            radius: 6
                            border.color: userConfigJsonArea.activeFocus ? "#4A90E2" : "#3E4E6F"
                            border.width: 1

                            ScrollView {
                                id: jsonScrollView
                                anchors.fill: parent
                                anchors.margins: 4
                                clip: true

                                TextArea {
                                    id: userConfigJsonArea
                                    width: jsonScrollView.width
                                    wrapMode: TextArea.WrapAnywhere
                                    font.family: "monospace"
                                    font.pixelSize: 13
                                    color: "#E8E8E8"

                                    // 🔥 KEY: remove internal styling
                                    background: null

                                    // optional padding for nicer spacing
                                    padding: 6

                                    placeholderText: '{\n  "TEC_TRIP": 40.0,\n  "EE_GAIN": 1.86,\n  "EE_THRESH": 9500.0\n}'
                                    text: ""
                                }
                            }
                        }

                        // Button row
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Rectangle {
                                width: 110; height: 32; radius: 6
                                color: loadJsonMA.containsMouse ? "#4A90E2" : "#3A3F4B"
                                border.color: loadJsonMA.containsMouse ? "#FFFFFF" : "#BDC3C7"
                                Behavior on color { ColorAnimation { duration: 120 } }
                                Text { anchors.centerIn: parent; text: "Load"; color: "#BDC3C7"; font.pixelSize: 13 }
                                MouseArea {
                                    id: loadJsonMA; anchors.fill: parent; hoverEnabled: true
                                    onClicked: {
                                        MOTIONInterface.readUserConfig()
                                        jsonStatus.text = "Loading..."
                                    }
                                }
                            }

                            Rectangle {
                                width: 110; height: 32; radius: 6
                                color: saveJsonMA.containsMouse ? "#27AE60" : "#2ECC71"
                                Behavior on color { ColorAnimation { duration: 120 } }
                                Text { anchors.centerIn: parent; text: "Save"; color: "white"; font.pixelSize: 13; font.bold: true }
                                MouseArea {
                                    id: saveJsonMA; anchors.fill: parent; hoverEnabled: true
                                    // Gate 2 (issue #47): confirm before writing config to the device.
                                    onClicked: userConfigSaveConfirmDialog.open()
                                }
                            }

                            Item { Layout.fillWidth: true }
                        }
                    }
                }
            }

            RowLayout {
                id: fpgaRow
                anchors.top: appRow.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: parent.height * 0.18
                anchors.topMargin: 15

                Rectangle {
                    id: appFpgaContainer
                    Layout.preferredWidth: fpgaRow.width
                    Layout.fillWidth: false
                    Layout.fillHeight: true
                    color: "#1E1E20"
                    radius: 10
                    border.color: "#3E4E6F"
                    border.width: 2

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        // ── Left narrow column: FPGAs label + indicator, refresh below ──
                        ColumnLayout {
                            Layout.preferredWidth: implicitWidth
                            Layout.minimumWidth: 110
                            Layout.fillHeight: true
                            spacing: 8

                            RowLayout {
                                spacing: 6
                                Text { text: "FPGAs"; font.pixelSize: 16; color: "#BDC3C7" }
                                Rectangle {
                                    width: 14; height: 14; radius: 7
                                    color: MOTIONInterface.consoleConnected ? "green" : "red"
                                    border.color: "black"; border.width: 1
                                }
                            }

                            Rectangle {
                                width: 30; height: 30; radius: 15
                                color: enabled ? "#2C3E50" : "#7F8C8D"
                                enabled: MOTIONInterface.consoleConnected

                                Text {
                                    text: "\u21BB"
                                    anchors.centerIn: parent
                                    font.pixelSize: 20
                                    font.family: iconFont.name
                                    color: enabled ? "white" : "#BDC3C7"
                                }

                                MouseArea {
                                    id: refreshFpgaMouseArea
                                    anchors.fill: parent
                                    enabled: parent.enabled
                                    hoverEnabled: true
                                    onClicked: { refreshFpgaInfo(); refreshFpgaLatest() }
                                    onEntered: if (parent.enabled) parent.color = "#34495E"
                                    onExited: parent.color = parent.enabled ? "#2C3E50" : "#7F8C8D"
                                }

                                ToolTip.visible: refreshFpgaMouseArea.containsMouse
                                ToolTip.text: "Refresh"
                                ToolTip.delay: 400
                            }

                            Item { Layout.fillHeight: true }
                        }

                        // Vertical divider
                        Rectangle { width: 1; Layout.fillHeight: true; color: "#3E4E6F" }

                        // ── TA panel ──
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 8

                                RowLayout {
                                    spacing: 8
                                    Layout.fillWidth: true
                                    Text { text: "TA"; font.pixelSize: 16; color: "#BDC3C7" }
                                    Item { Layout.fillWidth: true }
                                    Rectangle {
                                        width: 70; height: 28; radius: 8
                                        color: enabled ? "#E74C3C" : "#7F8C8D"
                                        enabled: MOTIONInterface.consoleConnected && !MOTIONInterface.fpgaFirmwareUpdateBusy
                                        Text { anchors.centerIn: parent; text: "Update"; color: parent.enabled ? "white" : "#BDC3C7"; font.pixelSize: 13; font.weight: Font.Bold }
                                        MouseArea {
                                            anchors.fill: parent; enabled: parent.enabled
                                            onClicked: {
                                                if (taFpgaLatestVersion === "N/A")
                                                    _startFpgaFromLocal("TA")
                                                else
                                                    _startFpgaUpdate("TA", taFpgaLatestVersion)
                                            }
                                            onEntered: if (parent.enabled) parent.color = "#C0392B"
                                            onExited: if (parent.enabled) parent.color = "#E74C3C"
                                        }
                                        Behavior on color { ColorAnimation { duration: 200 } }
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; height: 2; color: "#3E4E6F" }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 2
                                    columnSpacing: 10
                                    rowSpacing: 6

                                    Text { text: "FW:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 70 }
                                    Text { text: taFpgaFirmwareVersion; color: "#2ECC71"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                    Text { text: "Latest:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 70 }
                                    Text { text: taFpgaLatestVersion; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }
                                }

                            }
                        }

                        // Vertical divider
                        Rectangle { width: 1; Layout.fillHeight: true; color: "#3E4E6F" }

                        // ── Seed panel ──
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 8

                                RowLayout {
                                    spacing: 8
                                    Layout.fillWidth: true
                                    Text { text: "Seed"; font.pixelSize: 16; color: "#BDC3C7" }
                                    Item { Layout.fillWidth: true }
                                    Rectangle {
                                        width: 70; height: 28; radius: 8
                                        color: enabled ? "#E74C3C" : "#7F8C8D"
                                        enabled: MOTIONInterface.consoleConnected && !MOTIONInterface.fpgaFirmwareUpdateBusy
                                        Text { anchors.centerIn: parent; text: "Update"; color: parent.enabled ? "white" : "#BDC3C7"; font.pixelSize: 13; font.weight: Font.Bold }
                                        MouseArea {
                                            anchors.fill: parent; enabled: parent.enabled
                                            onClicked: {
                                                if (seedFpgaLatestVersion === "N/A")
                                                    _startFpgaFromLocal("SEED")
                                                else
                                                    _startFpgaUpdate("SEED", seedFpgaLatestVersion)
                                            }
                                            onEntered: if (parent.enabled) parent.color = "#C0392B"
                                            onExited: if (parent.enabled) parent.color = "#E74C3C"
                                        }
                                        Behavior on color { ColorAnimation { duration: 200 } }
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; height: 2; color: "#3E4E6F" }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 2
                                    columnSpacing: 10
                                    rowSpacing: 6

                                    Text { text: "FW:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 70 }
                                    Text { text: seedFpgaFirmwareVersion; color: "#2ECC71"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                    Text { text: "Latest:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 70 }
                                    Text { text: seedFpgaLatestVersion; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }
                                }

                            }
                        }

                        // Vertical divider
                        Rectangle { width: 1; Layout.fillHeight: true; color: "#3E4E6F" }

                        // ── Safety panel EE ──
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 8

                                RowLayout {
                                    spacing: 8
                                    Layout.fillWidth: true
                                    Text { text: "Safety EE"; font.pixelSize: 16; color: "#BDC3C7" }
                                    Item { Layout.fillWidth: true }
                                    Rectangle {
                                        width: 70; height: 28; radius: 8
                                        color: enabled ? "#E74C3C" : "#7F8C8D"
                                        enabled: MOTIONInterface.consoleConnected && !MOTIONInterface.fpgaFirmwareUpdateBusy
                                        Text { anchors.centerIn: parent; text: "Update"; color: parent.enabled ? "white" : "#BDC3C7"; font.pixelSize: 13; font.weight: Font.Bold }
                                        MouseArea {
                                            anchors.fill: parent; enabled: parent.enabled
                                            onClicked: {
                                                if (safetyFpgaLatestVersion === "N/A")
                                                    _startFpgaFromLocal("SAFETY_EE")
                                                else
                                                    _startFpgaUpdate("SAFETY_EE", safetyFpgaLatestVersion)
                                            }
                                            onEntered: if (parent.enabled) parent.color = "#C0392B"
                                            onExited: if (parent.enabled) parent.color = "#E74C3C"
                                        }
                                        Behavior on color { ColorAnimation { duration: 200 } }
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; height: 2; color: "#3E4E6F" }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 2
                                    columnSpacing: 10
                                    rowSpacing: 6

                                    Text { text: "FW:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 70 }
                                    Text {
                                        text: safetyEeFpgaFirmwareVersion
                                        color: "#2ECC71"
                                        font.pixelSize: 14
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }

                                    Text { text: "Latest:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 70 }
                                    Text { text: safetyFpgaLatestVersion; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }
                                }

                            }
                        }

                        // Vertical divider
                        Rectangle { width: 1; Layout.fillHeight: true; color: "#3E4E6F" }

                        // ── Safety panel OPT ──
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 8

                                RowLayout {
                                    spacing: 8
                                    Layout.fillWidth: true
                                    Text { text: "Safety OPT"; font.pixelSize: 16; color: "#BDC3C7" }
                                    Item { Layout.fillWidth: true }
                                    Rectangle {
                                        width: 70; height: 28; radius: 8
                                        color: enabled ? "#E74C3C" : "#7F8C8D"
                                        enabled: MOTIONInterface.consoleConnected && !MOTIONInterface.fpgaFirmwareUpdateBusy
                                        Text { anchors.centerIn: parent; text: "Update"; color: parent.enabled ? "white" : "#BDC3C7"; font.pixelSize: 13; font.weight: Font.Bold }
                                        MouseArea {
                                            anchors.fill: parent; enabled: parent.enabled
                                            onClicked: {
                                                if (safetyFpgaLatestVersion === "N/A")
                                                    _startFpgaFromLocal("SAFETY_OPT")
                                                else
                                                    _startFpgaUpdate("SAFETY_OPT", safetyFpgaLatestVersion)
                                            }
                                            onEntered: if (parent.enabled) parent.color = "#C0392B"
                                            onExited: if (parent.enabled) parent.color = "#E74C3C"
                                        }
                                        Behavior on color { ColorAnimation { duration: 200 } }
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; height: 2; color: "#3E4E6F" }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 2
                                    columnSpacing: 10
                                    rowSpacing: 6

                                    Text { text: "FW:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 70 }
                                    Text {
                                        text: safetyOptFpgaFirmwareVersion
                                        color: "#2ECC71"
                                        font.pixelSize: 14
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }

                                    Text { text: "Latest:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 70 }
                                    Text { text: safetyFpgaLatestVersion; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }
                                }

                            }
                        }
                    }

                    // Keep verify toggle visually near refresh without affecting RowLayout sizing.
                    CheckBox {
                        id: fpgaVerifyOverlay
                        text: "Verify"
                        checked: MOTIONInterface.fpgaFirmwareVerifyEnabled
                        enabled: MOTIONInterface.consoleConnected && !MOTIONInterface.fpgaFirmwareUpdateBusy
                        indicator.width: 16
                        indicator.height: 16
                        font.pixelSize: 13
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 8

                        onToggled: MOTIONInterface.fpgaFirmwareVerifyEnabled = checked

                        ToolTip.visible: hovered
                        ToolTip.text: "Enable FPGA post-program verify (slower)"
                        ToolTip.delay: 400
                    }
                }
            }

            Item {
                id: modulesArea
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.top: fpgaRow.bottom
                anchors.topMargin: 15

                RowLayout {
                    id: modulesRow
                    anchors.fill: parent
                    spacing: 20

                    // Console
                    Rectangle {
                        Layout.fillHeight: true
                        Layout.fillWidth: true
                        Layout.preferredWidth: modulesRow.width / 3
                        color: "#1E1E20"
                        radius: 10
                        border.color: "#3E4E6F"
                        border.width: 2

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 10

                            RowLayout {
                                spacing: 8
                                Layout.fillWidth: true

                                Text { text: "Console"; font.pixelSize: 16; color: "#BDC3C7" }
                                Rectangle {
                                    width: 14
                                    height: 14
                                    radius: 7
                                    color: MOTIONInterface.consoleConnected ? "green" : "red"
                                    border.color: "black"
                                    border.width: 1
                                }

                                Item { Layout.fillWidth: true }

                                // Lock-state control: 🔓 green = bare-metal (unlocked, click to install
                                // the bootloader) · 🔒 amber = bootloader installed (locked indicator).
                                // Boot mode is queried over normal comms (OW_CMD_BOOT_INFO) on connect,
                                // so this reflects real state without a DFU cycle -- but only where the
                                // firmware answers. Sensor firmware does; console firmware does not yet
                                // (issue #73), so a converted console still reads unlocked.
                                //
                                // A device that does not answer is DELIBERATELY shown unlocked with the
                                // install control live -- see deviceBootMode() in motion_connector.py for
                                // why. Do not change this to a locked or greyed-out icon. Installing is
                                // irreversible over USB, but the SDK aborts without writing if a
                                // bootloader is already present, so guessing wrong here costs an error
                                // message, not a device.
                                Rectangle {
                                    id: blConsoleLockBtn
                                    width: 30
                                    height: 30
                                    radius: 15
                                    visible: MOTIONInterface.consoleConnected
                                    property bool locked: bootModeRevision >= 0 && MOTIONInterface.deviceBootMode("console") === "Bootloader"
                                    property bool busy: MOTIONInterface.consoleFirmwareUpdateBusy
                                    property bool actionable: !locked && !busy
                                    color: busy ? "#7F8C8D" : "#2C3E50"

                                    Text {
                                        text: blConsoleLockBtn.locked ? "🔒" : "🔓"
                                        anchors.centerIn: parent
                                        font.pixelSize: 14
                                        color: "white"
                                    }

                                    MouseArea {
                                        id: installBlConsoleMouseArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: blConsoleLockBtn.actionable ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            if (!blConsoleLockBtn.actionable)
                                                return
                                            var tag = consoleLatestCombo.currentText
                                            if (!tag || tag === "")
                                                tag = consoleLatestFirmware
                                            _startBootloaderInstall("console", tag)
                                        }
                                        onEntered: if (blConsoleLockBtn.actionable) blConsoleLockBtn.color = "#34495E"
                                        onExited: blConsoleLockBtn.color = blConsoleLockBtn.busy ? "#7F8C8D" : "#2C3E50"
                                    }

                                    ToolTip.visible: installBlConsoleMouseArea.containsMouse
                                    ToolTip.text: blConsoleLockBtn.locked
                                        ? "Bootloader installed — device is locked (irreversible over USB)"
                                        : "Install bootloader — locks this device (irreversible)"
                                    ToolTip.delay: 400
                                }

                                ReleaseFolderButton {
                                    target: "console"
                                    visible: MOTIONInterface.consoleConnected
                                    onActivated: (target) => _startReleaseFolderUpdate(target)
                                }

                                Rectangle {
                                    width: 30
                                    height: 30
                                    radius: 15
                                    color: enabled ? "#2C3E50" : "#7F8C8D"
                                    enabled: MOTIONInterface.consoleConnected

                                    Text {
                                        text: "\u21BB"
                                        anchors.centerIn: parent
                                        font.pixelSize: 20
                                        font.family: iconFont.name
                                        color: enabled ? "white" : "#BDC3C7"
                                    }

                                    MouseArea {
                                        id: refreshConsoleMouseArea
                                        anchors.fill: parent
                                        enabled: parent.enabled
                                        hoverEnabled: true
                                        onClicked: { refreshConsoleInfo(); refreshConsoleLatest() }
                                        onEntered: if (parent.enabled) parent.color = "#34495E"
                                        onExited: parent.color = parent.enabled ? "#2C3E50" : "#7F8C8D"
                                    }

                                    ToolTip.visible: refreshConsoleMouseArea.containsMouse
                                    ToolTip.text: "Refresh"
                                    ToolTip.delay: 400
                                }
                            }

                            Rectangle { Layout.fillWidth: true; height: 2; color: "#3E4E6F" }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: 10
                                rowSpacing: 6

                                Text { text: "Device ID:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                TextEdit { text: consoleDeviceId; color: "#3498DB"; font.pixelSize: 14; readOnly: true; selectByMouse: true; selectionColor: "#3498DB"; selectedTextColor: "#FFFFFF"; clip: true; Layout.fillWidth: true }

                                Text { text: "Board Rev ID:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: consoleBoardRevId; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Firmware:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: consoleFirmwareVersion; color: "#2ECC71"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Latest Release:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: consoleLatestFirmware; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Published:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: consoleLatestFirmwareDate; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Select Release:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                ComboBox {
                                    id: consoleLatestCombo
                                    model: consoleReleasesModel.concat(["Upload File..."])
                                    currentIndex: consoleLatestIndex
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 32
                                    enabled: MOTIONInterface.consoleConnected
                                    onCurrentIndexChanged: consoleLatestIndex = currentIndex
                                }
                            }

                            Item { Layout.fillHeight: true }

                            Rectangle {
                                Layout.fillWidth: true
                                height: 40
                                radius: 10
                                color: enabled ? "#E74C3C" : "#7F8C8D"
                                enabled: MOTIONInterface.consoleConnected
                                    && consoleFirmwareVersion !== "N/A"
                                    && consoleDeviceId !== "N/A"
                                    && consoleBoardRevId !== "N/A"
                                    && !MOTIONInterface.consoleFirmwareUpdateBusy

                                Text {
                                    text: "Update Firmware"
                                    anchors.centerIn: parent
                                    color: parent.enabled ? "white" : "#BDC3C7"
                                    font.pixelSize: 18
                                    font.weight: Font.Bold
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: parent.enabled
                                    onClicked: {
                                        var tag = consoleLatestCombo.currentText
                                        if (!tag || tag === "")
                                            tag = consoleLatestFirmware
                                        if (tag === "Upload File...") {
                                            fwUploadTarget = "console"
                                            fwUploadDialog.open()
                                            return
                                        }
                                        consoleFwPercent = -1
                                        consoleFwMessage = ""
                                        consoleFwStageText = "Starting…"
                                        MOTIONInterface.beginConsoleFirmwareDownload(tag)
                                        fwProgressDialog.open()
                                    }
                                    onEntered: if (parent.enabled) parent.color = "#C0392B"
                                    onExited: if (parent.enabled) parent.color = "#E74C3C"
                                }

                                Behavior on color { ColorAnimation { duration: 200 } }
                            }

                        }
                    }

                    // Sensor Left
                    Rectangle {
                        Layout.fillHeight: true
                        Layout.fillWidth: true
                        Layout.preferredWidth: modulesRow.width / 3
                        color: "#1E1E20"
                        radius: 10
                        border.color: "#3E4E6F"
                        border.width: 2

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 10

                            RowLayout {
                                spacing: 8
                                Layout.fillWidth: true

                                Text { text: "Sensor (L)"; font.pixelSize: 16; color: "#BDC3C7" }
                                Rectangle {
                                    width: 14
                                    height: 14
                                    radius: 7
                                    color: MOTIONInterface.leftSensorConnected ? "green" : "red"
                                    border.color: "black"
                                    border.width: 1
                                }

                                Item { Layout.fillWidth: true }

                                // Lock-state control: 🔓 green = bare-metal (unlocked, click to install
                                // the bootloader) · 🔒 amber = bootloader installed (locked indicator).
                                // Boot mode is queried over normal comms (OW_CMD_BOOT_INFO) on connect,
                                // so this reflects real state without a DFU cycle -- but only where the
                                // firmware answers. Sensor firmware does; console firmware does not yet
                                // (issue #73), so a converted console still reads unlocked.
                                //
                                // A device that does not answer is DELIBERATELY shown unlocked with the
                                // install control live -- see deviceBootMode() in motion_connector.py for
                                // why. Do not change this to a locked or greyed-out icon. Installing is
                                // irreversible over USB, but the SDK aborts without writing if a
                                // bootloader is already present, so guessing wrong here costs an error
                                // message, not a device.
                                Rectangle {
                                    id: blLeftLockBtn
                                    width: 30
                                    height: 30
                                    radius: 15
                                    visible: MOTIONInterface.leftSensorConnected
                                    property bool locked: bootModeRevision >= 0 && MOTIONInterface.deviceBootMode("left") === "Bootloader"
                                    property bool busy: MOTIONInterface.consoleFirmwareUpdateBusy
                                    property bool actionable: !locked && !busy
                                    color: busy ? "#7F8C8D" : "#2C3E50"

                                    Text {
                                        text: blLeftLockBtn.locked ? "🔒" : "🔓"
                                        anchors.centerIn: parent
                                        font.pixelSize: 14
                                        color: "white"
                                    }

                                    MouseArea {
                                        id: installBlLeftMouseArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: blLeftLockBtn.actionable ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            if (!blLeftLockBtn.actionable)
                                                return
                                            var tag = leftLatestCombo.currentText
                                            if (!tag || tag === "")
                                                tag = leftLatestFirmware
                                            _startBootloaderInstall("left", tag)
                                        }
                                        onEntered: if (blLeftLockBtn.actionable) blLeftLockBtn.color = "#34495E"
                                        onExited: blLeftLockBtn.color = blLeftLockBtn.busy ? "#7F8C8D" : "#2C3E50"
                                    }

                                    ToolTip.visible: installBlLeftMouseArea.containsMouse
                                    ToolTip.text: blLeftLockBtn.locked
                                        ? "Bootloader installed — device is locked (irreversible over USB)"
                                        : "Install bootloader — locks this device (irreversible)"
                                    ToolTip.delay: 400
                                }

                                ReleaseFolderButton {
                                    target: "left"
                                    visible: MOTIONInterface.leftSensorConnected
                                    onActivated: (target) => _startReleaseFolderUpdate(target)
                                }

                                Rectangle {
                                    width: 30
                                    height: 30
                                    radius: 15
                                    color: enabled ? "#2C3E50" : "#7F8C8D"
                                    enabled: MOTIONInterface.leftSensorConnected

                                    Text {
                                        text: "\u21BB"
                                        anchors.centerIn: parent
                                        font.pixelSize: 20
                                        font.family: iconFont.name
                                        color: enabled ? "white" : "#BDC3C7"
                                    }

                                    MouseArea {
                                        id: refreshSensorLeftMouseArea
                                        anchors.fill: parent
                                        enabled: parent.enabled
                                        hoverEnabled: true
                                        onClicked: { refreshSensorInfo("left"); refreshSensorLatest("left") }
                                        onEntered: if (parent.enabled) parent.color = "#34495E"
                                        onExited: parent.color = parent.enabled ? "#2C3E50" : "#7F8C8D"
                                    }

                                    ToolTip.visible: refreshSensorLeftMouseArea.containsMouse
                                    ToolTip.text: "Refresh"
                                    ToolTip.delay: 400
                                }
                            }

                            Rectangle { Layout.fillWidth: true; height: 2; color: "#3E4E6F" }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: 10
                                rowSpacing: 6

                                Text { text: "Device ID:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                TextEdit { text: leftSensorDeviceId; color: "#3498DB"; font.pixelSize: 14; readOnly: true; selectByMouse: true; selectionColor: "#3498DB"; selectedTextColor: "#FFFFFF"; clip: true; Layout.fillWidth: true }

                                Text { text: "Firmware:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: leftSensorFirmwareVersion; color: "#2ECC71"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Latest Release:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: leftLatestFirmware; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Published:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: leftLatestFirmwareDate; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Select Release:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                ComboBox {
                                    id: leftLatestCombo
                                    model: leftReleasesModel.concat(["Upload File..."])
                                    currentIndex: leftLatestIndex
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 32
                                    enabled: MOTIONInterface.leftSensorConnected && leftReleasesModel.length > 0
                                    onCurrentIndexChanged: leftLatestIndex = currentIndex
                                }
                            }

                            Item { Layout.fillHeight: true }

                            Rectangle {
                                Layout.fillWidth: true
                                height: 40
                                radius: 10
                                color: enabled ? "#E74C3C" : "#7F8C8D"
                                enabled: MOTIONInterface.leftSensorConnected
                                    && leftSensorFirmwareVersion !== "N/A"
                                    && leftSensorDeviceId !== "N/A"

                                Text {
                                    text: "Update Firmware"
                                    anchors.centerIn: parent
                                    color: parent.enabled ? "white" : "#BDC3C7"
                                    font.pixelSize: 18
                                    font.weight: Font.Bold
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: parent.enabled
                                    onClicked: {
                                        var tag = leftLatestCombo.currentText
                                        if (!tag || tag === "")
                                            tag = leftLatestFirmware
                                        if (tag === "Upload File...") {
                                            fwUploadTarget = "left"
                                            fwUploadDialog.open()
                                            return
                                        }
                                        consoleFwPercent = -1
                                        consoleFwMessage = ""
                                        consoleFwStageText = "Starting…"
                                        MOTIONInterface.beginDeviceFirmwareDownload("left", tag)
                                        fwProgressDialog.open()
                                    }
                                    onEntered: if (parent.enabled) parent.color = "#C0392B"
                                    onExited: if (parent.enabled) parent.color = "#E74C3C"
                                }

                                Behavior on color { ColorAnimation { duration: 200 } }
                            }

                        }
                    }

                    // Sensor Right
                    Rectangle {
                        Layout.fillHeight: true
                        Layout.fillWidth: true
                        Layout.preferredWidth: modulesRow.width / 3
                        color: "#1E1E20"
                        radius: 10
                        border.color: "#3E4E6F"
                        border.width: 2

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 10

                            RowLayout {
                                spacing: 8
                                Layout.fillWidth: true

                                Text { text: "Sensor (R)"; font.pixelSize: 16; color: "#BDC3C7" }
                                Rectangle {
                                    width: 14
                                    height: 14
                                    radius: 7
                                    color: MOTIONInterface.rightSensorConnected ? "green" : "red"
                                    border.color: "black"
                                    border.width: 1
                                }

                                Item { Layout.fillWidth: true }

                                // Lock-state control: 🔓 green = bare-metal (unlocked, click to install
                                // the bootloader) · 🔒 amber = bootloader installed (locked indicator).
                                // Boot mode is queried over normal comms (OW_CMD_BOOT_INFO) on connect,
                                // so this reflects real state without a DFU cycle -- but only where the
                                // firmware answers. Sensor firmware does; console firmware does not yet
                                // (issue #73), so a converted console still reads unlocked.
                                //
                                // A device that does not answer is DELIBERATELY shown unlocked with the
                                // install control live -- see deviceBootMode() in motion_connector.py for
                                // why. Do not change this to a locked or greyed-out icon. Installing is
                                // irreversible over USB, but the SDK aborts without writing if a
                                // bootloader is already present, so guessing wrong here costs an error
                                // message, not a device.
                                Rectangle {
                                    id: blRightLockBtn
                                    width: 30
                                    height: 30
                                    radius: 15
                                    visible: MOTIONInterface.rightSensorConnected
                                    property bool locked: bootModeRevision >= 0 && MOTIONInterface.deviceBootMode("right") === "Bootloader"
                                    property bool busy: MOTIONInterface.consoleFirmwareUpdateBusy
                                    property bool actionable: !locked && !busy
                                    color: busy ? "#7F8C8D" : "#2C3E50"

                                    Text {
                                        text: blRightLockBtn.locked ? "🔒" : "🔓"
                                        anchors.centerIn: parent
                                        font.pixelSize: 14
                                        color: "white"
                                    }

                                    MouseArea {
                                        id: installBlRightMouseArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: blRightLockBtn.actionable ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            if (!blRightLockBtn.actionable)
                                                return
                                            var tag = rightLatestCombo.currentText
                                            if (!tag || tag === "")
                                                tag = rightLatestFirmware
                                            _startBootloaderInstall("right", tag)
                                        }
                                        onEntered: if (blRightLockBtn.actionable) blRightLockBtn.color = "#34495E"
                                        onExited: blRightLockBtn.color = blRightLockBtn.busy ? "#7F8C8D" : "#2C3E50"
                                    }

                                    ToolTip.visible: installBlRightMouseArea.containsMouse
                                    ToolTip.text: blRightLockBtn.locked
                                        ? "Bootloader installed — device is locked (irreversible over USB)"
                                        : "Install bootloader — locks this device (irreversible)"
                                    ToolTip.delay: 400
                                }

                                ReleaseFolderButton {
                                    target: "right"
                                    visible: MOTIONInterface.rightSensorConnected
                                    onActivated: (target) => _startReleaseFolderUpdate(target)
                                }

                                Rectangle {
                                    width: 30
                                    height: 30
                                    radius: 15
                                    color: enabled ? "#2C3E50" : "#7F8C8D"
                                    enabled: MOTIONInterface.rightSensorConnected

                                    Text {
                                        text: "\u21BB"
                                        anchors.centerIn: parent
                                        font.pixelSize: 20
                                        font.family: iconFont.name
                                        color: enabled ? "white" : "#BDC3C7"
                                    }

                                    MouseArea {
                                        id: refreshSensorRightMouseArea
                                        anchors.fill: parent
                                        enabled: parent.enabled
                                        hoverEnabled: true
                                        onClicked: { refreshSensorInfo("right"); refreshSensorLatest("right") }
                                        onEntered: if (parent.enabled) parent.color = "#34495E"
                                        onExited: parent.color = parent.enabled ? "#2C3E50" : "#7F8C8D"
                                    }

                                    ToolTip.visible: refreshSensorRightMouseArea.containsMouse
                                    ToolTip.text: "Refresh"
                                    ToolTip.delay: 400
                                }
                            }

                            Rectangle { Layout.fillWidth: true; height: 2; color: "#3E4E6F" }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: 10
                                rowSpacing: 6

                                Text { text: "Device ID:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                TextEdit { text: rightSensorDeviceId; color: "#3498DB"; font.pixelSize: 14; readOnly: true; selectByMouse: true; selectionColor: "#3498DB"; selectedTextColor: "#FFFFFF"; clip: true; Layout.fillWidth: true }

                                Text { text: "Firmware:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: rightSensorFirmwareVersion; color: "#2ECC71"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Latest Release:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: rightLatestFirmware; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Published:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                Text { text: rightLatestFirmwareDate; color: "#3498DB"; font.pixelSize: 14; elide: Text.ElideRight; Layout.fillWidth: true }

                                Text { text: "Select Release:"; color: "#BDC3C7"; font.pixelSize: 14; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: 120 }
                                ComboBox {
                                    id: rightLatestCombo
                                    model: rightReleasesModel.concat(["Upload File..."])
                                    currentIndex: rightLatestIndex
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 32
                                    enabled: MOTIONInterface.rightSensorConnected && rightReleasesModel.length > 0
                                    onCurrentIndexChanged: rightLatestIndex = currentIndex
                                }
                            }

                            Item { Layout.fillHeight: true }

                            Rectangle {
                                Layout.fillWidth: true
                                height: 40
                                radius: 10
                                color: enabled ? "#E74C3C" : "#7F8C8D"
                                enabled: MOTIONInterface.rightSensorConnected
                                    && rightSensorFirmwareVersion !== "N/A"
                                    && rightSensorDeviceId !== "N/A"

                                Text {
                                    text: "Update Firmware"
                                    anchors.centerIn: parent
                                    color: parent.enabled ? "white" : "#BDC3C7"
                                    font.pixelSize: 18
                                    font.weight: Font.Bold
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: parent.enabled
                                    onClicked: {
                                        var tag = rightLatestCombo.currentText
                                        if (!tag || tag === "")
                                            tag = rightLatestFirmware
                                        if (tag === "Upload File...") {
                                            fwUploadTarget = "right"
                                            fwUploadDialog.open()
                                            return
                                        }
                                        consoleFwPercent = -1
                                        consoleFwMessage = ""
                                        consoleFwStageText = "Starting…"
                                        MOTIONInterface.beginDeviceFirmwareDownload("right", tag)
                                        fwProgressDialog.open()
                                    }
                                    onEntered: if (parent.enabled) parent.color = "#C0392B"
                                    onExited: if (parent.enabled) parent.color = "#E74C3C"
                                }

                                Behavior on color { ColorAnimation { duration: 200 } }
                            }

                        }
                    }
                }
            }
        }
    }

    FontLoader {
        id: iconFont
        source: "../assets/fonts/keenicons-outline.ttf"
    }

    // Busy overlay shown while reading user config from device
    Rectangle {
        anchors.fill: parent
        radius: parent.radius
        color: "#80000000"
        visible: userConfigLoading
        z: 100

        BusyIndicator {
            anchors.centerIn: parent
            running: userConfigLoading
            width: 64
            height: 64
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.verticalCenter
            anchors.topMargin: 44
            text: "Reading device configuration…"
            color: "#BDC3C7"
            font.pixelSize: 14
        }
    }

    // Gate 2 (issue #47): second confirmation before a configuration write.
    // Fires on every Save; not suppressed by the startup warranty acceptance,
    // which guards a different thing.
    ConfirmDialog {
        id: userConfigSaveConfirmDialog
        title: "Confirm Configuration Change"
        warningText: "Warning: Modifying your hardware configuration can cause " +
                     "permanent damage, system instability, or render your device " +
                     "completely unusable. If you are unsure about a configuration " +
                     "change, please contact technical support for assistance."
        questionText: "Are you sure you want to proceed?"
        onConfirmed: {
            MOTIONInterface.setUserConfigJson(userConfigJsonArea.text)
            jsonStatus.text = "Saving..."
        }
    }

    // Bootloader installation. Deliberately blunt: this is one of the few
    // things in the app that a user cannot undo from the app.
    ConfirmDialog {
        id: bootloaderWarningDialog
        title: "Install Bootloader — Irreversible"
        warningText: "This permanently converts the " + blInstallTarget +
                     " to run the secure bootloader. It CANNOT be undone over USB: " +
                     "afterwards the device only accepts signed firmware, and returning " +
                     "it to a normal image requires an ST-LINK/SWD debugger. The device " +
                     "will also refuse any firmware older than the newest it has run."
        // The local-file path is the only thing that can catch a wrong pick
        // (validation is filename-only), so show the full path rather than
        // just the filename when the pending install came from a browsed
        // file. The release-tag case has no path -- keep it reading as it
        // always has.
        questionText: "Install the bootloader from " +
                     (blInstallLocalPath !== "" ? blInstallLocalPath : blInstallTag) + "?"
        confirmText: "Install Bootloader"
        declineText: "Cancel"
        onConfirmed: {
            consoleFwPercent = -1
            consoleFwMessage = ""
            consoleFwStageText = "Starting…"
            blResultOkTitle = "Bootloader Installed"
            blResultFailTitle = "Bootloader Install Failed"
            fwProgressDialog.open()
            if (blInstallLocalPath !== "")
                MOTIONInterface.installBootloaderFromLocal(blInstallTarget, blInstallLocalPath)
            else
                MOTIONInterface.installBootloader(blInstallTarget, blInstallTag)
        }
    }

    // Update from a release folder. The connector has already picked and
    // verified the images; this states what may happen to the device.
    ConfirmDialog {
        id: releaseFolderUpdateDialog
        title: "Update From Release Folder"
        warningText: "The " + rfTarget + " will be brought to the firmware in this " +
                     "folder, whatever it is running now. If it has no bootloader, or " +
                     "one older than 1.2.0, the bootloader is installed or replaced " +
                     "first. That CANNOT be undone over USB: afterwards the device only " +
                     "accepts firmware signed for the new bootloader, and its bootloader " +
                     "can only be changed again on the bench. DO NOT power off or unplug " +
                     "the device until the update has finished."
        questionText: rfFolder + "\n\n" + rfSummary + "\n\nUpdate the " + rfTarget + "?"
        confirmText: "Update"
        declineText: "Cancel"
        onConfirmed: {
            consoleFwPercent = -1
            consoleFwMessage = ""
            consoleFwStageText = "Starting…"
            blResultOkTitle = "Firmware Update Complete"
            blResultFailTitle = "Firmware Update Failed"
            fwProgressDialog.open()
            MOTIONInterface.updateFromReleaseFolder(rfTarget, rfFolder)
        }
    }

}
