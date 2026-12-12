import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "samu2kdotcom.llama-swap"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string pluginDir: {
    var u = Qt.resolvedUrl(".").toString()
    if (u.indexOf("file://") === 0) {
      u = u.slice(7)
    }
    if (u.length > 1 && u.charAt(u.length - 1) === "/") {
      u = u.slice(0, u.length - 1)
    }
    return decodeURIComponent(u)
  }
  readonly property string helperScript: pluginDir + "/scripts/llama_swap_ctl.py"

  // State properties (avoiding colliding names like state/visible/enabled)
  property string healthStatus: "ready"
  property string endpointUrl: "http://127.0.0.1:8080/v1"
  property int pollIntervalMs: 10000
  property bool vramAvailable: false
  property real vramUsedGb: 0.0
  property real vramTotalGb: 0.0
  property real vramFreeGb: 0.0
  property int vramPct: 0
  property string loadedModel: ""
  property string loadedState: ""
  property string pendingModel: ""
  property int modelCount: 0
  property var modelList: []
  property bool popupOpen: false
  property bool autoRefresh: true
  property bool refreshing: false

  function close() {
    popupOpen = false
  }

  function sanitizePlain(val, maxLen) {
    var s = String(val === undefined || val === null ? "" : val)
    s = s.replace(/[<>]/g, "").replace(/[\r\n\t]+/g, " ").trim()
    if (maxLen && s.length > maxLen) {
      return s.slice(0, maxLen)
    }
    return s
  }

  function filterCategory(cat) {
    var out = []
    if (!modelList || !modelList.length) {
      return out
    }
    var lim = Math.min(modelList.length, 32)
    for (var i = 0; i < lim; i++) {
      var item = modelList[i]
      if (item && item.category === cat) {
        out.push(item)
      }
    }
    return out
  }

  function applySnapshot(raw) {
    if (!raw || raw.length > 131072) {
      return
    }
    try {
      var d = JSON.parse(raw)
      if (!d || typeof d !== "object") {
        return
      }
      var h = sanitizePlain(d.health, 16)
      root.healthStatus = (h === "ready" || h === "active" || h === "starting" || h === "offline")
        ? h
        : "offline"
      root.endpointUrl = sanitizePlain(d.endpoint, 80)
      var secs = parseInt(d.pollSeconds, 10) || 10
      root.pollIntervalMs = Math.max(3000, Math.min(300000, secs * 1000))
      root.vramAvailable = Boolean(d.vramAvailable)
      root.vramUsedGb = Number(d.vramUsedGb) || 0
      root.vramTotalGb = Number(d.vramTotalGb) || 0
      root.vramFreeGb = Number(d.vramFreeGb) || 0
      root.vramPct = Math.max(0, Math.min(100, parseInt(d.vramPct, 10) || 0))
      root.loadedModel = sanitizePlain(d.loadedModel, 48)
      root.loadedState = sanitizePlain(d.loadedState, 16)

      var parsed = []
      if (Array.isArray(d.models)) {
        var lim = Math.min(d.models.length, 32)
        for (var i = 0; i < lim; i++) {
          var m = d.models[i]
          if (!m || typeof m !== "object") {
            continue
          }
          parsed.push({
            id: sanitizePlain(m.id, 64),
            name: sanitizePlain(m.name || m.id, 64),
            description: sanitizePlain(m.description, 90),
            category: sanitizePlain(m.category, 8),
            modelState: sanitizePlain(m.modelState, 16)
          })
        }
      }
      root.modelList = parsed
      root.modelCount = parsed.length
      if (root.pendingModel.length > 0 && root.loadedModel === root.pendingModel && root.loadedState === "ready") {
        root.pendingModel = ""
      }
    } catch (e) {
      root.healthStatus = "offline"
    }
  }

  function refreshNow() {
    if (statusProc.running) {
      return
    }
    root.refreshing = true
    statusProc.running = true
  }

  function unloadAll() {
    if (actionProc.running) {
      return
    }
    root.pendingModel = ""
    actionProc.command = ["python3", root.helperScript, "--unload"]
    actionProc.running = true
  }

  function toggleModel(modelId, isLoaded) {
    if (actionProc.running || !modelId) {
      return
    }
    var safeId = sanitizePlain(modelId, 64)
    if (isLoaded) {
      root.pendingModel = ""
      actionProc.command = ["python3", root.helperScript, "--unload", safeId]
    } else {
      root.pendingModel = safeId
      actionProc.command = ["python3", root.helperScript, "--load", safeId]
    }
    actionProc.running = true
  }

  function openWebUi() {
    if (uiProc.running) {
      return
    }
    uiProc.running = true
    root.popupOpen = false
  }

  function statusColor() {
    if (root.healthStatus === "ready") {
      return "#a6e3a1"
    }
    if (root.healthStatus === "active" || root.healthStatus === "starting") {
      return "#f9e2af"
    }
    return "#f38ba8"
  }

  function barLabelText() {
    if (root.healthStatus === "offline") {
      return "\u{F08AE} " + strings.t("bar.offline")
    }
    if (root.pendingModel.length > 0) {
      return "\u{F08AE} " + root.pendingModel + "…"
    }
    if ((root.healthStatus === "active" || root.healthStatus === "starting") && root.loadedModel.length > 0) {
      return "\u{F08AE} " + root.loadedModel
    }
    return "\u{F08AE} " + strings.t("bar.ready")
  }

  function buildTooltip() {
    var freeStr = Commons.I18n.formatNumber(root.vramFreeGb, 1)
    if (root.healthStatus === "offline") {
      return sanitizePlain(strings.t("tooltip.offline"), 140)
    }
    if (root.healthStatus === "active" || root.healthStatus === "starting") {
      return sanitizePlain(
        strings.t("tooltip.active").arg(root.loadedModel).arg(freeStr),
        140
      )
    }
    return sanitizePlain(
      strings.t("tooltip.ready")
        .arg(root.endpointUrl)
        .arg(freeStr)
        .arg(Commons.I18n.formatNumber(root.modelCount)),
      140
    )
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  Process {
    id: statusProc
    command: ["python3", root.helperScript, "--json"]
    running: false
    stdout: StdioCollector {
      onStreamFinished: {
        root.applySnapshot(this.text)
        root.refreshing = false
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.refreshing = false
      }
    }
  }

  Process {
    id: actionProc
    command: ["python3", root.helperScript, "--unload"]
    running: false
    onExited: {
      root.pendingModel = ""
      postActionTimer.restart()
    }
  }

  Process {
    id: uiProc
    command: ["python3", root.helperScript, "--open-ui"]
    running: false
  }

  Timer {
    id: pollTimer
    interval: root.pollIntervalMs
    repeat: true
    running: root.autoRefresh
    onTriggered: root.refreshNow()
  }

  Timer {
    id: postActionTimer
    interval: 600
    repeat: false
    running: false
    onTriggered: root.refreshNow()
  }

  Component.onCompleted: root.refreshNow()

  onPopupOpenChanged: {
    if (popupOpen) {
      root.refreshNow()
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barLabelText()
    active: root.healthStatus === "offline"
    tooltipText: root.buildTooltip()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.refreshNow()
      } else {
        root.popupOpen = !root.popupOpen
      }
    }

    Rectangle {
      width: Style.space(6)
      height: Style.space(6)
      radius: width / 2
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: Style.space(4)
      anchors.rightMargin: Style.space(3)
      color: root.statusColor()

      Behavior on color {
        ColorAnimation {
          duration: Style.duration(180)
          easing.type: Easing.OutCubic
        }
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(420))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      // Header: title + traffic-light pill
      RowLayout {
        width: parent.width
        spacing: Style.space(8)

        PlainText {
          text: "\u{F08AE}  " + strings.t("title")
          font.pixelSize: Style.font.subtitle
          font.bold: true
          Layout.fillWidth: true
        }

        Rectangle {
          radius: Style.space(10)
          color: Qt.rgba(0, 0, 0, 0.25)
          border.width: 1
          border.color: root.statusColor()
          implicitWidth: pillRow.implicitWidth + Style.space(14)
          implicitHeight: pillRow.implicitHeight + Style.space(6)

          Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: Style.space(5)

            Rectangle {
              width: Style.space(7)
              height: Style.space(7)
              radius: width / 2
              anchors.verticalCenter: parent.verticalCenter
              color: root.statusColor()
            }

            PlainText {
              font.pixelSize: Math.max(10, Style.font.body - 2)
              font.bold: true
              color: root.statusColor()
              text: root.pendingModel.length > 0
                ? strings.t("status.starting").arg(root.pendingModel)
                : (root.healthStatus === "ready"
                  ? strings.t("status.ready")
                  : (root.healthStatus === "starting"
                    ? strings.t("status.starting").arg(root.loadedModel)
                    : (root.healthStatus === "active"
                      ? strings.t("status.active").arg(root.loadedModel)
                      : strings.t("status.offline"))))
            }
          }
        }
      }

      // Endpoint + VRAM telemetry card
      Rectangle {
        width: parent.width
        radius: Style.space(8)
        color: Qt.rgba(1, 1, 1, 0.05)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.08)
        implicitHeight: infoCol.implicitHeight + Style.space(14)

        Column {
          id: infoCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Style.space(8)
          spacing: Style.space(5)

          RowLayout {
            width: parent.width
            PlainText {
              text: root.endpointUrl
              font.pixelSize: Math.max(10, Style.font.body - 2)
              font.bold: true
              Layout.fillWidth: true
            }
            PlainText {
              text: strings.tn("summary.models", root.modelCount)
                .arg(Commons.I18n.formatNumber(root.modelCount))
              font.pixelSize: Math.max(10, Style.font.body - 2)
              opacity: 0.72
            }
          }

          Rectangle {
            visible: root.vramAvailable
            width: parent.width
            height: Style.space(6)
            radius: Style.space(3)
            color: Qt.rgba(1, 1, 1, 0.1)

            Rectangle {
              height: parent.height
              radius: parent.radius
              width: Math.max(Style.space(4), parent.width * Math.min(1.0, root.vramPct / 100.0))
              color: root.vramPct > 82 ? "#f38ba8" : (root.vramPct > 50 ? "#f9e2af" : "#a6e3a1")

              Behavior on width {
                NumberAnimation {
                  duration: Style.duration(180)
                  easing.type: Easing.OutCubic
                }
              }
            }
          }

          PlainText {
            text: root.vramAvailable
              ? strings.t("vram.line")
                .arg(Commons.I18n.formatNumber(root.vramUsedGb, 1))
                .arg(Commons.I18n.formatNumber(root.vramTotalGb, 1))
                .arg(Commons.I18n.formatNumber(root.vramFreeGb, 1))
              : strings.t("vram.unavailable")
            font.pixelSize: Math.max(10, Style.font.body - 2)
            opacity: 0.78
          }
        }
      }

      // Empty state
      PlainText {
        visible: root.modelCount === 0
        width: parent.width
        text: strings.t("empty.models")
        font.pixelSize: Math.max(10, Style.font.body - 2)
        opacity: 0.65
        horizontalAlignment: Text.AlignHCenter
      }

      // Model inventory grouped by category with 1-click load/unload per model
      Repeater {
        model: [
          { key: "LLM", titleKey: "section.llm", icon: "\u{F0B79}" },
          { key: "TTS", titleKey: "section.tts", icon: "\u{F057E}" },
          { key: "STT", titleKey: "section.stt", icon: "\u{F036C}" },
          { key: "IMAGE", titleKey: "section.image", icon: "\u{F02E9}" },
          { key: "EMBED", titleKey: "section.embed", icon: "\u{F01BC}" }
        ]

        delegate: Column {
          id: catSection
          required property var modelData
          property var items: root.filterCategory(modelData.key)
          width: column.width
          visible: items.length > 0
          spacing: Style.space(4)

          PlainText {
            text: catSection.modelData.icon + "  " + strings.t(catSection.modelData.titleKey)
            font.pixelSize: Math.max(10, Style.font.body - 2)
            font.bold: true
            opacity: 0.7
          }

          Repeater {
            model: catSection.items

            delegate: Rectangle {
              id: modelRow
              required property var modelData
              property bool isLoaded: modelData.modelState !== "unloaded"
              property bool isPending: root.pendingModel === modelData.id
              width: catSection.width
              radius: Style.space(6)
              color: isLoaded ? Qt.rgba(0.65, 0.89, 0.63, 0.12) : Qt.rgba(1, 1, 1, 0.03)
              border.width: isLoaded ? 1 : 0
              border.color: isLoaded ? "#a6e3a1" : "transparent"
              implicitHeight: rowLayout.implicitHeight + Style.space(8)

              RowLayout {
                id: rowLayout
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(6)
                spacing: Style.space(6)

                Rectangle {
                  width: Style.space(6)
                  height: Style.space(6)
                  radius: width / 2
                  color: modelRow.isPending
                    ? "#f9e2af"
                    : (modelRow.isLoaded ? "#a6e3a1" : Qt.rgba(1, 1, 1, 0.25))
                }

                Column {
                  Layout.fillWidth: true
                  spacing: Style.space(1)

                  PlainText {
                    width: parent.width
                    text: modelRow.modelData.id
                    font.pixelSize: Math.max(10, Style.font.body - 2)
                    font.bold: true
                  }

                  PlainText {
                    visible: modelRow.modelData.description.length > 0
                    width: parent.width
                    text: modelRow.modelData.description
                    font.pixelSize: Math.max(10, Style.font.body - 3)
                    opacity: 0.66
                  }
                }

                // 1-click per-model Load / Unload button
                Rectangle {
                  id: rowActionBtn
                  radius: Style.space(5)
                  color: rowActionArea.containsMouse
                    ? (modelRow.isLoaded ? Qt.rgba(0.95, 0.55, 0.66, 0.28) : Qt.rgba(0.65, 0.89, 0.63, 0.26))
                    : Qt.rgba(1, 1, 1, 0.08)
                  implicitWidth: rowActionTxt.implicitWidth + Style.space(12)
                  implicitHeight: Style.space(22)
                  scale: rowActionArea.pressed ? 0.95 : 1.0
                  Behavior on scale {
                    NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
                  }

                  PlainText {
                    id: rowActionTxt
                    anchors.centerIn: parent
                    font.pixelSize: Math.max(9, Style.font.body - 3)
                    font.bold: true
                    color: modelRow.isPending
                      ? "#f9e2af"
                      : (modelRow.isLoaded ? "#f38ba8" : "#a6e3a1")
                    text: modelRow.isPending
                      ? strings.t("model.loading")
                      : (modelRow.isLoaded ? strings.t("model.unload") : strings.t("model.load"))
                  }

                  MouseArea {
                    id: rowActionArea
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !actionProc.running && root.healthStatus !== "offline"
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleModel(modelRow.modelData.id, modelRow.isLoaded)
                  }
                }
              }
            }
          }
        }
      }

      // Footer actions row
      RowLayout {
        width: parent.width
        spacing: Style.space(6)

        Rectangle {
          Layout.fillWidth: true
          radius: Style.space(6)
          color: unloadArea.containsMouse
            ? Qt.rgba(0.95, 0.55, 0.66, 0.26)
            : Qt.rgba(1, 1, 1, 0.08)
          implicitHeight: Style.space(28)
          scale: unloadArea.pressed ? 0.96 : 1.0
          Behavior on scale {
            NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }

          PlainText {
            anchors.centerIn: parent
            font.pixelSize: Math.max(10, Style.font.body - 2)
            font.bold: true
            text: "\u{F01EA} " + strings.t("action.unloadAll")
          }

          MouseArea {
            id: unloadArea
            anchors.fill: parent
            hoverEnabled: true
            enabled: !actionProc.running && root.healthStatus !== "offline"
            cursorShape: Qt.PointingHandCursor
            onClicked: root.unloadAll()
          }
        }

        Rectangle {
          Layout.fillWidth: true
          radius: Style.space(6)
          color: uiArea.containsMouse
            ? Qt.rgba(1, 1, 1, 0.18)
            : Qt.rgba(1, 1, 1, 0.08)
          implicitHeight: Style.space(28)
          scale: uiArea.pressed ? 0.96 : 1.0
          Behavior on scale {
            NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }

          PlainText {
            anchors.centerIn: parent
            font.pixelSize: Math.max(10, Style.font.body - 2)
            font.bold: true
            text: "\u{F03CC} " + strings.t("action.ui")
          }

          MouseArea {
            id: uiArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.openWebUi()
          }
        }

        Rectangle {
          radius: Style.space(6)
          color: autoArea.containsMouse
            ? Qt.rgba(1, 1, 1, 0.18)
            : Qt.rgba(1, 1, 1, 0.08)
          implicitWidth: autoTxt.implicitWidth + Style.space(14)
          implicitHeight: Style.space(28)
          scale: autoArea.pressed ? 0.96 : 1.0
          Behavior on scale {
            NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }

          PlainText {
            id: autoTxt
            anchors.centerIn: parent
            font.pixelSize: Math.max(10, Style.font.body - 2)
            opacity: root.autoRefresh ? 1.0 : 0.6
            text: root.autoRefresh ? strings.t("action.auto.on") : strings.t("action.auto.off")
          }

          MouseArea {
            id: autoArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.autoRefresh = !root.autoRefresh
          }
        }

        Rectangle {
          radius: Style.space(6)
          color: refreshArea.containsMouse
            ? Qt.rgba(1, 1, 1, 0.18)
            : Qt.rgba(1, 1, 1, 0.08)
          implicitWidth: Style.space(28)
          implicitHeight: Style.space(28)
          scale: refreshArea.pressed ? 0.96 : 1.0
          Behavior on scale {
            NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }

          PlainText {
            anchors.centerIn: parent
            font.pixelSize: Style.font.body
            text: "\u{F0450}"
          }

          MouseArea {
            id: refreshArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.refreshNow()
          }
        }
      }

      PlainText {
        width: parent.width
        text: strings.t("footer.hint")
        font.pixelSize: Math.max(9, Style.font.body - 3)
        opacity: 0.55
        horizontalAlignment: Text.AlignHCenter
      }
    }
  }
}
