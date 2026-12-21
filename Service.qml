import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Janela do cofre-login: cartão com borda sobre fundo escurecido, nas cores do polkit. O daemon
// (bin/cofre-login, nesta pasta) a abre por IPC com um pedido em JSON:
//   { id, nonce, modo: "senha-mestra" | "confirmar" | "novo-login" | "escolher", host, para, sessao, opcoes }
// e a resposta volta pelo stdin de `cofre-login responder`, nunca por argv.
// O nonce só existe aqui e no daemon: sem ele, ninguém responde por você.
Item {
  id: root

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  property string fontFamily: Style.font.menuFamily
  property color accent: Commons.Color.polkit.accent
  property color background: Commons.Color.polkit.background
  property color foreground: Commons.Color.polkit.text
  property color border: Commons.Color.polkit.border
  property color borderError: Commons.Color.polkit.borderError
  property var borderSpec: Border.surfaceSpec("polkit", errorFlash ? "border-error" : "border", errorFlash ? borderError : border, Math.max(1, Style.space(2)), "border-alpha")
  property color scrim: Commons.Color.polkit.scrim
  readonly property int cornerRadius: Style.cornerRadius
  property int contentMargin: Style.spacing.panelPadding
  property int fieldHeight: Math.max(Style.space(42), Style.spacing.controlHeight)

  property var pedido: null
  property int escolha: 0
  // Login novo em três passos: 0 usuário, 1 senha, 2 código de 2 fatores.
  property int etapa: 0
  property string novoUsuario: ""
  property string novaSenha: ""
  property bool enviado: false
  property bool errorFlash: false
  property int shakeOffset: 0

  readonly property bool dialogVisible: pedido !== null
  readonly property string modo: pedido ? pedido.modo : ""
  readonly property string host: pedido ? pedido.host : ""
  readonly property var opcoes: pedido ? pedido.opcoes : []
  readonly property string para: pedido ? pedido.para : ""
  readonly property string sessao: pedido ? pedido.sessao : ""
  readonly property bool comLista: modo === "confirmar" || modo === "escolher"
  readonly property bool comCampo: modo === "senha-mestra" || modo === "novo-login" || modo === "sudo"
  readonly property bool ocultar: modo === "senha-mestra" || modo === "sudo" || (modo === "novo-login" && etapa === 1)

  // Lista de contas: até 9 linhas à vista (menos em tela baixa); o resto, com a barra de rolagem.
  readonly property int maxOpcoes: 200
  // O endereço guardado no item vai sempre numa segunda linha, para a pessoa ver de que site é o login.
  readonly property bool comGuardado: opcoes.some(function(o) { return !!o.guardado })
  readonly property int linhaAltura: comGuardado ? Style.space(50) : Math.max(Style.space(34), Math.round(fieldHeight * 0.8))
  readonly property int linhasVisiveis: Math.max(3, Math.min(9, Math.floor(panel.height * 0.6 / linhaAltura)))
  readonly property int areaAltura: comLista && opcoes.length > 1 ? Math.min(opcoes.length, linhasVisiveis) * linhaAltura : (comGuardado ? linhaAltura : fieldHeight)
  readonly property int cardWidth: Math.min(Style.space(460), Math.max(Style.space(300), panel.width - Style.gapsOut * 2))

  ShellIpc {
    target: "iagoleal.cofre-login"
    function perguntar(pedidoJson: string): string { return root.abrir(pedidoJson) }
    function errada(id: string): string {
      if (root.pedido && root.pedido.id === id) root.falhou()
      return "ok"
    }
    function fechar(id: string): string {
      if (root.pedido && root.pedido.id === id) root.limpar()
      return "ok"
    }
  }

  function curto(s, n) {
    var t = String(s === undefined || s === null ? "" : s).replace(/[\r\n\t]+/g, " ")
    return t.length > n ? t.slice(0, n - 1) + "…" : t
  }

  // Valida o que chega por IPC antes de mostrar qualquer coisa.
  function abrir(json) {
    var p
    try { p = JSON.parse(String(json)) } catch (e) { return "erro: pedido ilegível" }
    if (!p || !/^[0-9a-f]{16}$/.test(String(p.id)) || !/^[A-Za-z0-9_-]{16,64}$/.test(String(p.nonce)))
      return "erro: pedido inválido"
    if (["senha-mestra", "confirmar", "novo-login", "escolher", "sudo"].indexOf(p.modo) === -1) return "erro: modo inválido"
    if (!/^[a-z0-9.-]{1,253}$/.test(String(p.host))) return "erro: host inválido"
    // Site que levou a este login (SSO): só contexto para a pessoa conferir.
    var para = /^[a-z0-9.-]{1,253}$/.test(String(p.para || "")) ? String(p.para) : ""
    // Sessão de agente que pediu (o daemon descobre pelo processo, não pelo agente).
    var sessao = curto(p.sessao, 90).replace(/[\u0000-\u001f\u007f]/g, "")
    var opcoes = []
    if (Array.isArray(p.opcoes)) {
      for (var i = 0; i < Math.min(p.opcoes.length, maxOpcoes); i++)
        opcoes.push({ usuario: curto(p.opcoes[i].usuario, 80), nome: curto(p.opcoes[i].nome, 60),
                      guardado: /^[a-z0-9.-]{1,253}(:[0-9]{1,5})?$/.test(String(p.opcoes[i].guardado || "")) ? String(p.opcoes[i].guardado) : "",
                      outro: p.opcoes[i].outro !== false })
    }
    if ((p.modo === "confirmar" || p.modo === "escolher") && opcoes.length === 0) return "erro: sem opções"
    if (p.modo === "confirmar" && opcoes.some(function(o) { return o.guardado === "" })) return "erro: sem endereço guardado"
    limpar()
    pedido = { id: String(p.id), nonce: String(p.nonce), modo: p.modo, host: String(p.host), para: para, sessao: sessao, comando: curto(p.comando, 160), opcoes: opcoes }
    Qt.callLater(refocus)
    lista.contentY = 0
    return "ok"
  }

  function limpar() {
    pedido = null
    escolha = 0
    etapa = 0
    novoUsuario = ""
    novaSenha = ""
    enviado = false
    errorFlash = false
    campo.text = ""
  }

  function refocus() {
    if (!dialogVisible) return
    if (comCampo) campo.forceActiveFocus()
    else keyCatcher.forceActiveFocus()
  }

  function enviar(resposta) {
    if (!pedido) return
    responder.carga = JSON.stringify({ id: pedido.id, nonce: pedido.nonce, resposta: resposta })
    responder.stdinEnabled = true
    responder.running = true
  }

  function confirmar() {
    if (!pedido || enviado || errorFlash) return
    if (comLista) {
      // Rolada para longe, a opção marcada volta à vista antes de valer: ninguém confirma sem ver.
      var topo = escolha * linhaAltura
      if (lista.rolavel && (topo + linhaAltura <= lista.contentY || topo >= lista.contentY + lista.height)) {
        lista.mostrar(escolha)
        return
      }
      enviar({ acao: "ok", opcao: escolha })
      limpar()
    } else if (modo === "sudo") {
      if (campo.text.length === 0) return
      enviar({ acao: "ok", senha: campo.text })
      limpar()
    } else if (modo === "senha-mestra") {
      if (campo.text.length === 0) return
      enviado = true
      enviar({ acao: "ok", senha: campo.text })
      campo.text = ""
      keyCatcher.forceActiveFocus()
    } else if (modo === "novo-login") {
      if (etapa === 0) {
        if (campo.text.trim().length === 0) return
        novoUsuario = campo.text.trim()
        etapa = 1
        campo.text = ""
      } else if (etapa === 1) {
        if (campo.text.length === 0) return
        novaSenha = campo.text
        etapa = 2
        campo.text = ""
      } else {
        enviar({ acao: "ok", usuario: novoUsuario, senha: novaSenha, codigo: campo.text.trim() })
        limpar()
      }
    }
  }

  function cancelar() {
    if (!pedido) return
    enviar({ acao: "cancelar" })
    limpar()
  }

  function falhou() {
    enviado = false
    errorFlash = true
    campo.text = ""
    errorTimer.restart()
    shakeAnimation.restart()
    Qt.callLater(refocus)
  }

  function titulo() {
    if (modo === "sudo") return strings.t("sudo.title")
    if (modo === "senha-mestra") return strings.t("unlock.title")
    if (modo === "confirmar") return strings.t("confirm.title").arg(host)
    if (modo === "escolher") return strings.t("choose.title").arg(para !== "" ? para : host)
    if (modo === "novo-login") return strings.t("new.title").arg(host)
    return ""
  }

  function subtitulo() {
    if (modo === "sudo") return pedido.comando !== "" ? strings.t("sudo.subtitle").arg(pedido.comando) : ""
    if (modo === "senha-mestra" && para !== "") return strings.t("unlock.subtitleVia").arg(host).arg(para)
    var base = subtituloBase()
    return para !== "" && modo !== "escolher" ? strings.t("via").arg(para) + "  ·  " + base : base
  }

  function subtituloBase() {
    if (modo === "senha-mestra") return strings.t("unlock.subtitle").arg(host)
    if (modo === "confirmar") return strings.t(opcoes.length > 1 ? "confirm.hintMany" : "confirm.hint")
    if (modo === "escolher") return strings.t("choose.hint").arg(host)
    if (modo === "novo-login") return strings.t("new.subtitle")
    return ""
  }

  function marcador() {
    if (errorFlash) return strings.t("wrong")
    if (enviado) return strings.t("checking")
    if (modo === "sudo") return strings.t("sudo.placeholder")
    if (modo === "senha-mestra") return strings.t("unlock.placeholder")
    if (modo === "novo-login") return strings.t(etapa === 0 ? "new.user" : (etapa === 1 ? "new.password" : "new.code"))
    return ""
  }

  function opcaoTexto(i) {
    if (!comLista || i === undefined || i < 0 || i >= opcoes.length) return ""
    var o = opcoes[i]
    var quem = o.usuario !== "" ? o.usuario : strings.t("confirm.noUser")
    var extra = o.nome !== "" && o.nome !== host ? "  ·  " + o.nome : ""
    return quem + extra
  }


  Timer {
    id: errorTimer
    interval: 1200
    onTriggered: root.errorFlash = false
  }

  SequentialAnimation {
    id: shakeAnimation
    NumberAnimation { target: root; property: "shakeOffset"; to: -8; duration: Style.duration(35); easing.type: Easing.OutQuad }
    NumberAnimation { target: root; property: "shakeOffset"; to: 8; duration: Style.duration(50); easing.type: Easing.InOutQuad }
    NumberAnimation { target: root; property: "shakeOffset"; to: 0; duration: Style.duration(55); easing.type: Easing.OutQuad }
  }

  // O que você digitou vai pelo stdin e o stdin fecha logo depois.
  Process {
    id: responder
    property string carga: ""
    command: [decodeURIComponent(Qt.resolvedUrl("bin/cofre-login").toString().replace(/^file:\/\//, "")), "responder"]
    onStarted: {
      write(carga)
      carga = ""
      stdinEnabled = false
    }
  }

  PanelWindow {
    id: panel
    Binding { target: panel.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
    Binding { target: panel.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }

    visible: root.dialogVisible
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-cofre-login"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    // Fundo bem escurecido, para o cartão não se confundir com o terminal atrás.
    Rectangle { anchors.fill: parent; color: root.scrim }
    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.45 }
    MouseArea { anchors.fill: parent; onClicked: root.refocus() }

    // Halo suave na cor de destaque em volta do cartão.
    Rectangle {
      anchors.centerIn: card
      anchors.horizontalCenterOffset: root.shakeOffset
      width: card.width + Style.space(16)
      height: card.height + Style.space(16)
      radius: root.cornerRadius + Style.space(8)
      color: Util.alpha(root.errorFlash ? root.borderError : root.accent, 0.12)
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: conteudo.implicitHeight + card.contentTopInset + card.contentBottomInset
      radius: root.cornerRadius
      anchors.centerIn: parent
      anchors.horizontalCenterOffset: root.shakeOffset
      color: root.background
      borderSpec: root.borderSpec
      padding: Style.space(20)

      MouseArea { anchors.fill: parent; onClicked: root.refocus() }

      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            root.cancelar()
            event.accepted = true
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.confirmar()
            event.accepted = true
          } else if (root.comLista && root.opcoes.length > 1
                     && (event.key === Qt.Key_Down || event.key === Qt.Key_Tab || event.key === Qt.Key_J)) {
            root.escolha = (root.escolha + 1) % root.opcoes.length
            event.accepted = true
          } else if (root.comLista && root.opcoes.length > 1
                     && (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab || event.key === Qt.Key_K)) {
            root.escolha = (root.escolha + root.opcoes.length - 1) % root.opcoes.length
            event.accepted = true
          }
        }
      }

      Column {
        id: conteudo
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: card.contentLeftInset
        anchors.rightMargin: card.contentRightInset
        anchors.topMargin: card.contentTopInset
        spacing: Style.space(14)

        // ---- cabeçalho: quem pediu, o quê, e a dica
        Column {
          width: parent.width
          spacing: Style.space(6)

          Rectangle {
            visible: root.sessao !== ""
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(parent.width, sessaoText.implicitWidth + Style.space(20))
            height: sessaoText.implicitHeight + Style.space(8)
            radius: height / 2
            color: Util.alpha(root.accent, 0.16)

            Text {
              id: sessaoText
              anchors.centerIn: parent
              width: Math.min(implicitWidth, parent.parent.width - Style.space(20))
              textFormat: Text.PlainText
              text: strings.t("from").arg(root.sessao)
              color: root.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideMiddle
            }
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.titulo()
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.subtitle
            font.bold: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            visible: text !== ""
            textFormat: Text.PlainText
            text: root.subtitulo()
            color: root.foreground
            opacity: 0.6
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
          }
        }

        Rectangle { width: parent.width; height: 1; color: Util.alpha(root.foreground, 0.12) }

        // ---- corpo: lista de opções ou campo
        Row {
          width: parent.width
          spacing: Style.space(12)

          Text {
            width: Style.space(26)
            height: root.comLista && (root.opcoes.length > 1 || root.comGuardado) ? root.linhaAltura : root.fieldHeight
            textFormat: Text.PlainText
            text: root.modo === "sudo" ? "" : root.modo === "confirmar" ? "" : root.modo === "escolher" ? "" : (root.modo === "novo-login" ? "" : "")
            color: root.errorFlash ? Commons.Color.polkit.textError : root.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.iconLarge
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
          }

          Item {
            width: parent.width - Style.space(38)
            height: root.areaAltura

            Flickable {
              id: lista
              readonly property bool rolavel: contentHeight > height
              anchors.fill: parent
              visible: root.comLista
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              interactive: rolavel
              contentWidth: width
              contentHeight: root.opcoes.length > 1 ? root.opcoes.length * root.linhaAltura : height

              // Rola só o necessário para a linha i aparecer inteira.
              function mostrar(i) {
                if (!rolavel) return
                cancelFlick()
                var topo = i * root.linhaAltura
                if (topo < contentY) contentY = topo
                else if (topo + root.linhaAltura > contentY + height) contentY = topo + root.linhaAltura - height
              }

              // Setas e Tab levam a lista até a opção marcada.
              Connections {
                target: root
                function onEscolhaChanged() { lista.mostrar(root.escolha) }
              }

              // Sempre à vista quando há mais opções do que cabem.
              ScrollBar.vertical: ScrollBar {
                id: barra
                policy: lista.rolavel ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                width: Style.space(8)
                padding: 0
                minimumSize: 0.1
                background: Rectangle { radius: width / 2; color: Util.alpha(root.foreground, 0.08) }
                contentItem: Rectangle {
                  radius: width / 2
                  color: Util.alpha(root.accent, barra.pressed ? 1 : (barra.hovered ? 0.85 : 0.6))
                }
              }

              Column {
                Repeater {
                  model: root.comLista ? root.opcoes.length : 0

                  Rectangle {
                    id: linha
                    required property int index
                    readonly property bool atual: index === root.escolha
                    readonly property string guardado: root.opcoes[index] ? root.opcoes[index].guardado : ""
                    readonly property bool outro: guardado !== "" && root.opcoes[index].outro
                    width: lista.width - (lista.rolavel ? barra.width + Style.space(6) : 0)
                    height: root.opcoes.length > 1 || root.comGuardado ? root.linhaAltura : root.fieldHeight
                    radius: root.cornerRadius
                    color: atual && root.opcoes.length > 1 ? Util.alpha(root.accent, 0.2)
                           : (linhaMouse.containsMouse ? Util.alpha(root.foreground, 0.07) : "transparent")
                    border.width: atual && root.opcoes.length > 1 ? 1 : 0
                    border.color: Util.alpha(root.accent, 0.6)

                    Text {
                      anchors.fill: parent
                      anchors.leftMargin: root.opcoes.length > 1 ? Style.space(12) : 0
                      anchors.rightMargin: Style.space(12)
                      anchors.bottomMargin: linha.guardado !== "" ? parent.height * 0.42 : 0
                      textFormat: Text.PlainText
                      text: root.opcaoTexto(linha.index)
                      color: linha.atual ? root.foreground : Util.alpha(root.foreground, 0.7)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      verticalAlignment: Text.AlignVCenter
                      elide: Text.ElideMiddle
                    }

                    // O rótulo nunca é cortado. O endereço comprido perde o começo: o domínio, no fim, é o que importa.
                    Item {
                      anchors.fill: parent
                      anchors.leftMargin: root.opcoes.length > 1 ? Style.space(12) : 0
                      anchors.rightMargin: Style.space(12)
                      anchors.topMargin: parent.height * 0.42
                      visible: linha.guardado !== ""

                      Text {
                        id: rotuloGuardado
                        height: parent.height
                        textFormat: Text.PlainText
                        text: strings.t(linha.outro ? "confirm.other" : "confirm.saved") + " "
                        color: linha.outro ? root.accent : Util.alpha(root.foreground, 0.7)
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        verticalAlignment: Text.AlignVCenter
                      }

                      Text {
                        anchors.left: rotuloGuardado.right
                        anchors.right: parent.right
                        height: parent.height
                        textFormat: Text.PlainText
                        text: linha.guardado
                        color: rotuloGuardado.color
                        font: rotuloGuardado.font
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideLeft
                      }
                    }

                    MouseArea {
                      id: linhaMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        root.escolha = linha.index
                        root.confirmar()
                      }
                    }
                  }
                }
              }
            }

            // Campo com fundo próprio e borda que acende com o foco.
            Rectangle {
              anchors.fill: parent
              visible: root.comCampo
              radius: root.cornerRadius
              color: Util.alpha(root.foreground, 0.05)
              border.width: 1
              border.color: root.errorFlash ? Commons.Color.polkit.textError
                            : (campo.activeFocus ? Util.alpha(root.accent, 0.8) : Util.alpha(root.foreground, 0.15))

              TextInput {
                id: campo
                anchors.fill: parent
                anchors.leftMargin: Style.space(12)
                anchors.rightMargin: Style.space(12)
                verticalAlignment: TextInput.AlignVCenter
                activeFocusOnPress: true
                selectByMouse: true
                clip: true
                selectionColor: Util.alpha(root.accent, 0.45)
                selectedTextColor: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                echoMode: root.ocultar ? TextInput.Password : TextInput.Normal
                passwordCharacter: "•"
                inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                color: root.errorFlash ? Commons.Color.polkit.textError : root.foreground
                cursorVisible: activeFocus && !root.enviado && !root.errorFlash
                readOnly: root.enviado || root.errorFlash
                enabled: root.dialogVisible
                onAccepted: root.confirmar()
                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Escape) {
                    root.cancelar()
                    event.accepted = true
                  }
                }
                HoverHandler { enabled: !campo.readOnly; cursorShape: Qt.IBeamCursor }
              }

              Text {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: Style.space(12)
                anchors.rightMargin: Style.space(12)
                anchors.verticalCenter: parent.verticalCenter
                visible: campo.text.length === 0
                textFormat: Text.PlainText
                text: root.marcador()
                color: root.errorFlash ? Commons.Color.polkit.textError : root.foreground
                opacity: root.errorFlash ? 1 : 0.4
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                elide: Text.ElideRight
              }
            }
          }
        }

        // ---- botões
        Row {
          anchors.right: parent.right
          spacing: Style.space(10)

          Repeater {
            model: root.modo === "confirmar" ? ["cancel", "fill"]
                   : (root.modo === "escolher" ? ["cancel", "choose"] : ["cancel", "next"])

            Rectangle {
              id: botao
              required property string modelData
              readonly property bool principal: modelData !== "cancel"
              width: Math.ceil(botaoText.implicitWidth) + Style.space(28)
              height: Math.max(Style.space(32), Math.ceil(botaoText.implicitHeight) + Style.space(12))
              radius: root.cornerRadius
              color: principal ? (botaoMouse.containsMouse ? Qt.lighter(root.accent, 1.12) : root.accent)
                     : (botaoMouse.containsMouse ? Util.alpha(root.foreground, 0.08) : "transparent")
              border.width: principal ? 0 : 1
              border.color: Util.alpha(root.foreground, 0.25)
              opacity: principal && root.enviado ? 0.5 : 1
              Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.InOutQuad } }

              Text {
                id: botaoText
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: strings.t(botao.modelData)
                color: botao.principal ? root.background : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: botao.principal
              }

              MouseArea {
                id: botaoMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: botao.principal ? root.confirmar() : root.cancelar()
              }
            }
          }
        }
      }
    }
  }
}
