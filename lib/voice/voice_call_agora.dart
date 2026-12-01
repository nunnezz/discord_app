import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../config/app_config.dart';

// =========================================================================
// CHAMADA DE VOZ/VÍDEO MULTIUSUÁRIO — Agora RTC Engine
// =========================================================================
//
// POR QUE NÃO WEBRTC PURO?
// WebRTC "puro" (via package:flutter_webrtc) conecta cada participante
// diretamente aos outros (topologia mesh). Com 2 pessoas funciona bem;
// com 5+ cada dispositivo precisa enviar seu próprio áudio/vídeo N-1
// vezes, o que sobrecarrega upload e CPU rapidinho. Para "várias pessoas
// no mesmo canal de voz" como o Discord faz de verdade, você precisa de
// um SFU (Selective Forwarding Unit) — um servidor que recebe uma cópia
// de cada participante e redistribui. Montar e escalar isso do zero é um
// projeto em si; por isso a recomendação é usar um serviço gerenciado.
//
// COMO CONFIGURAR:
// 1. Crie uma conta grátis em https://console.agora.io
// 2. Crie um projeto e copie o "App ID" (NÃO é a mesma coisa que a
//    "chave" — não confunda com as credenciais do Supabase).
// 3. Para produção, você precisa de um pequeno servidor (pode ser uma
//    Supabase Edge Function!) que gera um "token" temporário de acesso
//    por chamada — nunca gere o token direto no app, isso exige o
//    "App Certificate", que é secreto. Em modo de teste, o Agora permite
//    entrar em canais SEM token (Project → Config → "Testing mode"),
//    ótimo para prototipar antes de configurar o servidor de tokens.
//
// PERMISSÕES:
// - Android: adicione no AndroidManifest.xml:
//     <uses-permission android:name="android.permission.RECORD_AUDIO" />
//     <uses-permission android:name="android.permission.CAMERA" />
//     <uses-permission android:name="android.permission.INTERNET" />
// - iOS: adicione no Info.plist as chaves NSMicrophoneUsageDescription e
//   NSCameraUsageDescription.
// - Web: funciona direto no Chrome/Edge (pede permissão do navegador).

class VoiceCallService {
  RtcEngineEx? _engine;
  bool _screenCaptureActive = false;

  /// Dimensões reais (largura x altura) de cada stream de vídeo, por uid,
  /// relatadas pelo callback onVideoSizeChanged. Serve para a UI montar um
  /// AspectRatio fiel (compartilhamento de tela em retrato, por exemplo,
  /// não deve ser esticado no quadro).
  final Map<int, ({int width, int height})> videoSizes = {};
  String? _screenChannelName;
  int? _screenUid;

  /// Diagnóstico VISÍVEL NA TELA (sem logcat): por uid remoto, um texto
  /// curto com o último estado/tamanho/estatísticas de vídeo relatados
  /// pelos callbacks do Agora. A UI de chamada mostra isso sobreposto no
  /// quadro do participante que transmite a tela.
  final ValueNotifier<Map<int, String>> remoteVideoDebug =
      ValueNotifier<Map<int, String>>({});
  final Map<int, String> _debugStateByUid = {};
  final Map<int, String> _debugSizeByUid = {};
  final Map<int, String> _debugStatsByUid = {};

  void _updateRemoteVideoDebug(int uid) {
    final state = _debugStateByUid[uid] ?? '';
    final size = _debugSizeByUid[uid] ?? '';
    final stats = _debugStatsByUid[uid] ?? '';
    final parts = [
      if (state.isNotEmpty) state,
      if (size.isNotEmpty) size,
      if (stats.isNotEmpty) stats,
    ];
    final map = Map<int, String>.from(remoteVideoDebug.value);
    if (parts.isEmpty) {
      map.remove(uid);
    } else {
      map[uid] = parts.join(' | ');
    }
    remoteVideoDebug.value = map;
  }

  /// Chame ao entrar no canal de voz. `channelName` pode ser, por
  /// exemplo, o nome do canal de voz do Discord-clone (ex: "Sala Geral").
  /// `uid` pode ser 0 para o Agora gerar um automaticamente.
  ///
  /// IMPORTANTE: o Future desta função resolve quando o COMANDO de
  /// entrar foi enviado, não quando a conexão de fato foi confirmada.
  /// A confirmação real chega depois, de forma assíncrona, por
  /// `onJoinSuccess` — e qualquer falha (token inválido, permissão
  /// negada, etc.) chega por `onErrorOccurred`. Sem esses dois
  /// callbacks, uma falha de conexão fica invisível: a tela mostraria
  /// "conectado" mesmo sem áudio nenhum trafegando de verdade.
  Future<void> joinChannel({
    required String channelName,
    int? voiceUid, // uid único deste cliente (colisão expulsa o anterior)
    int? screenShareUid,
    String? screenShareToken,
    required void Function(int uid) onUserJoined,
    required void Function(int uid) onUserLeft,
    void Function(int uid)? onJoinSuccess,
    void Function(String errorDescription)? onErrorOccurred,
    void Function(bool sharing)? onScreenShareStateChanged,
    void Function(int uid, int width, int height)? onVideoSizeChanged,
    String? token, // null = modo de teste (App em "Testing mode")
  }) async {
    final appId = AppConfig.agoraAppId;
    if (appId.isEmpty) {
      throw StateError('AGORA_APP_ID não configurado no .env');
    }
    _screenChannelName = channelName;
    _screenUid = kIsWeb ? null : screenShareUid;

    _engine = createAgoraRtcEngineEx();
    await _engine!.initialize(RtcEngineContext(appId: appId));

    await _engine!.enableAudio();
    await _engine!.enableVideo();

    _engine!.registerEventHandler(
      RtcEngineEventHandler(
        onJoinChannelSuccess: (connection, elapsed) {
          debugPrint(
              'Entrou no canal $channelName de verdade (confirmado pelo Agora)');
          final uid = connection.localUid;
          if (uid != null) {
            if (kIsWeb) _screenUid = uid;
            onJoinSuccess?.call(uid);
          }
        },
        onUserJoined: (connection, remoteUid, elapsed) {
          debugPrint('[call] onUserJoined uid=$remoteUid');
          // Eco próprio: a conexão extra de tela (joinChannelEx) publica
          // com o screenUid LOCAL e a conexão principal o enxerga como
          // "outro participante" — sem isso, o tablet ouve a própria
          // transmissão. Silencia áudio E vídeo desse uid no ato.
          if (!kIsWeb && remoteUid == _screenUid) {
            try {
              _engine?.muteRemoteAudioStream(uid: remoteUid, mute: true);
              _engine?.muteRemoteVideoStream(uid: remoteUid, mute: true);
            } catch (_) {}
            return; // não é participante remoto de verdade
          }
          onUserJoined(remoteUid);
        },
        onUserOffline: (connection, remoteUid, reason) {
          debugPrint('[call] onUserOffline uid=$remoteUid motivo=$reason');
          onUserLeft(remoteUid);
        },
        onError: (err, msg) {
          final description = '$err — $msg';
          debugPrint('Erro Agora: $description');
          onErrorOccurred?.call('Falha Agora (outro): $description');
        },
        onConnectionStateChanged: (connection, state, reason) {
          debugPrint('Estado da conexão Agora: $state (motivo: $reason)');
          final isScreenConnection = connection.localUid != null &&
              connection.localUid == _screenUid;
          // -17 (errJoinChannelRejected) enquanto já conectado = join
          // duplicado do canal principal; ignorar em vez de alarmar.
          if (reason.toString().contains('connectionChangedRejected') &&
              state != ConnectionStateType.connectionStateFailed) {
            return;
          }
          if (state == ConnectionStateType.connectionStateFailed) {
            final reasonName = reason.toString();
            if (isScreenConnection) {
              // Só o compartilhamento falhou: mensagem discreta, sem
              // derrubar a chamada de voz.
              onErrorOccurred?.call('Compartilhamento de tela indisponível '
                  '(${_screenUid ?? 0}: $reasonName)');
            } else {
              onErrorOccurred?.call(
                  'Falha Agora (voz): conexão falhou — $reasonName');
            }
          }
        },
        onTokenPrivilegeWillExpire: (connection, token) {
          debugPrint('Token do Agora vai expirar — renovando...');
        },
        onRemoteVideoStateChanged: (connection, remoteUid, state, reason,
            elapsed) {
          debugPrint('[VIDEO] onRemoteVideoStateChanged '
              'uid=$remoteUid state=$state reason=$reason');
          _debugStateByUid[remoteUid] =
              'estado=$state motivo=$reason';
          _updateRemoteVideoDebug(remoteUid);
        },
        onFirstRemoteVideoFrame: (connection, remoteUid, width, height,
            elapsed) {
          debugPrint('[VIDEO] onFirstRemoteVideoFrame uid=$remoteUid '
              'width=$width height=$height');
          _debugSizeByUid[remoteUid] = '${width}x$height';
          _updateRemoteVideoDebug(remoteUid);
        },
        onFirstRemoteVideoDecoded: (connection, remoteUid, width, height,
            elapsed) {
          debugPrint('[VIDEO] onFirstRemoteVideoDecoded uid=$remoteUid '
              'width=$width height=$height');
          _debugSizeByUid[remoteUid] = '${width}x$height';
          _updateRemoteVideoDebug(remoteUid);
        },
        onRemoteVideoStats: (connection, stats) {
          final uid = stats.uid;
          if (uid == null) return;
          final text = '${stats.width}x${stats.height} '
              'recv=${stats.receivedBitrate}kbps '
              'dec=${stats.decoderOutputFrameRate}fps '
              'render=${stats.rendererOutputFrameRate}fps';
          debugPrint('[VIDEO] onRemoteVideoStats uid=$uid $text');
          _debugSizeByUid[uid] = '${stats.width}x${stats.height}';
          _debugStatsByUid[uid] = text;
          _updateRemoteVideoDebug(uid);
        },
        onUserMuteVideo: (connection, remoteUid, muted) {
          debugPrint('[VIDEO] onUserMuteVideo uid=$remoteUid muted=$muted');
        },
        onUserEnableVideo: (connection, remoteUid, enabled) {
          debugPrint(
              '[VIDEO] onUserEnableVideo uid=$remoteUid enabled=$enabled');
        },
        onVideoSizeChanged: (connection, sourceType, uid, width, height,
            rotation) {
          debugPrint('[VIDEO] onVideoSizeChanged uid=$uid '
              'width=$width height=$height');
          _debugSizeByUid[uid] = '${width}x$height';
          _updateRemoteVideoDebug(uid);
          videoSizes[uid] = (width: width, height: height);
          onVideoSizeChanged?.call(uid, width, height);
        },
        onLocalVideoStateChanged: (source, state, reason) async {
          debugPrint(
            'Estado do vídeo local Agora: fonte=$source, estado=$state, motivo=$reason',
          );
          debugPrint('[VIDEO] onLocalVideoStateChanged source=$source '
              'state=$state reason=$reason');
          if (source != VideoSourceType.videoSourceScreen &&
              source != VideoSourceType.videoSourceScreenPrimary) {
            return;
          }
          if (state == LocalVideoStreamState.localVideoStreamStateCapturing ||
              state == LocalVideoStreamState.localVideoStreamStateEncoding) {
            onScreenShareStateChanged?.call(true);
          } else if (state ==
                  LocalVideoStreamState.localVideoStreamStateStopped ||
              state == LocalVideoStreamState.localVideoStreamStateFailed) {
            onScreenShareStateChanged?.call(false);
            _screenCaptureActive = false;
            try {
              await _updateScreenPublishing(false);
            } catch (error) {
              onErrorOccurred?.call(
                'Não foi possível encerrar a transmissão de tela: $error',
              );
            }
          }
        },
      ),
    );

    await _engine!.joinChannel(
      token: token ?? '', // vazio = modo de teste
      channelId: channelName,
      // uid ÚNICO por cliente: colisão de uid expulsa o anterior do canal
      // (era o bug do "usuário some" quando um segundo conectava).
      uid: voiceUid ?? 0,
      options: kIsWeb
          ? const ChannelMediaOptions(
              clientRoleType: ClientRoleType.clientRoleBroadcaster,
              channelProfile: ChannelProfileType.channelProfileCommunication,
              publishCameraTrack: false,
              publishScreenTrack: true,
              publishSecondaryScreenTrack: true,
              publishScreenCaptureVideo: true,
              // Na web NÃO publicamos áudio de tela na entrada: o track
              // de tela do getDisplayMedia pode ficar preto quando o
              // pedido de áudio acompanha o vídeo (bug do iris-web-rtc).
              // O publish real acontece via _updateScreenPublishing(true)
              // depois, com o track já criado.
              publishScreenCaptureAudio: false,
            )
          : const ChannelMediaOptions(
              clientRoleType: ClientRoleType.clientRoleBroadcaster,
              channelProfile: ChannelProfileType.channelProfileCommunication,
              publishCameraTrack: false,
            ),
    );
    if (!kIsWeb) {
      if (screenShareUid == null || screenShareToken == null) {
        throw ArgumentError(
          'A conexão de compartilhamento exige UID e token nas plataformas nativas.',
        );
      }
      await _engine!.joinChannelEx(
        token: screenShareToken,
        connection: RtcConnection(
          channelId: channelName,
          localUid: screenShareUid,
        ),
        options: const ChannelMediaOptions(
          autoSubscribeAudio: false,
          autoSubscribeVideo: false,
          publishMicrophoneTrack: false,
          publishCameraTrack: false,
          publishScreenTrack: true,
          publishSecondaryScreenTrack: true,
          publishScreenCaptureVideo: true,
          // Conexão extra de tela (joinChannelEx, nativo): publica o
          // áudio da tela também — sem tocar em autoSubscribe*.
          publishScreenCaptureAudio: true,
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          channelProfile: ChannelProfileType.channelProfileCommunication,
        ),
      );
    }
  }

  Future<void> toggleMic(bool muted) async {
    await _engine?.muteLocalAudioStream(muted);
  }

  Future<void> toggleCamera(bool enabled) async {
    final engine = _engine;
    if (engine == null) return;
    if (enabled) {
      await engine.enableLocalVideo(true);
      await engine.startPreview();
      await engine.updateChannelMediaOptions(
        const ChannelMediaOptions(publishCameraTrack: true),
      );
    } else {
      await engine.updateChannelMediaOptions(
        const ChannelMediaOptions(publishCameraTrack: false),
      );
      await engine.stopPreview();
    }
  }

  Future<List<ScreenCaptureSourceInfo>> getScreenCaptureSources() async {
    final engine = _engine;
    if (engine == null) throw StateError('A chamada ainda não foi iniciada.');
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.windows &&
            defaultTargetPlatform != TargetPlatform.macOS)) {
      return const [];
    }
    return engine.getScreenCaptureSources(
      thumbSize: const SIZE(width: 120, height: 68),
      iconSize: const SIZE(width: 48, height: 48),
      includeScreen: true,
    );
  }

  Future<void> startScreenShare({
    required int uid,
    ScreenCaptureSourceInfo? source,
  }) async {
    final engine = _engine;
    if (engine == null) throw StateError('A chamada ainda não foi iniciada.');

    if (kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      throw UnsupportedError(
        'Compartilhamento de tela não funciona na versão web do Cord no iPhone. '
        'Use um computador; para compartilhar no iPhone, é necessário um app iOS nativo com ReplayKit.',
      );
    }

    if (kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      throw UnsupportedError(
        'O navegador Android não oferece a captura de tela exigida pela versão web do Cord. '
        'Use um computador ou um app Android nativo com suporte a compartilhamento.',
      );
    }

    if (defaultTargetPlatform == TargetPlatform.iOS && !kIsWeb) {
      throw UnsupportedError(
        'Compartilhamento no app iOS exige a extensão Broadcast Upload do Agora, que ainda não está configurada.',
      );
    }

    try {
      if (kIsWeb) {
        // WEB: captura SÓ vídeo, SEM pedir áudio. Com captureAudio:true,
        // o createScreenTrack do iris-web-rtc pede vídeo+áudio no mesmo
        // getDisplayMedia; quando o navegador só entrega o áudio (ou
        // recusa o conjunto), o VÍDEO fica preto e o SOM continua —
        // exatamente o sintoma reportado. A recusa NÃO lança exceção,
        // então try/catch não ajuda: evitar o pedido é o único jeito
        // confiável. (Áudio de tela no web fica indisponível; no
        // Android/Windows é capturado normalmente.)
        //
        // IMPORTANTE: se uma captura anterior deixou um track de tela
        // no estado do plugin, o createScreenTrack ESCONDE a criação de
        // um novo (early-return quando já existe package do mesmo
        // sourceType). Por isso paramos a captura anterior antes.
        try {
          await engine.stopScreenCapture();
        } catch (_) {}
        debugPrint('[VIDEO] web: iniciando startScreenCapture (só vídeo, '
            'sem videoParams — parâmetros de qualidade quebravam a captura '
            'no caminho web do iris)');
        await engine.startScreenCapture(
          // Parâmetros MÍNIMOS: qualquer campo de qualidade extra
          // (videoParams/dimensions/frameRate/bitrate/contentHint) faz a
          // tradução NATIVE_* do iris-web-rtc gerar um config que o
          // createScreenVideoTrack recusa — e o vídeo fica preto (a
          // recusa não lança exceção). Sem eles, o AgoraJS usa os
          // defaults e a captura funciona.
          const ScreenCaptureParameters2(
            captureAudio: false,
            captureVideo: true,
          ),
        );
      } else if (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) {
        // Android/iOS nativo: áudio da tela LIGADO — o sistema captura o
        // som do dispositivo (Android 10+ via AudioPlaybackCapture).
        await engine.startScreenCapture(
          const ScreenCaptureParameters2(
            captureAudio: true,
            captureVideo: true,
            audioParams: ScreenAudioParameters(
              sampleRate: 16000,
              channels: 2,
              captureSignalVolume: 100,
            ),
          ),
        );
      } else if (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS) {
        if (source?.sourceId == null) {
          throw StateError('Selecione uma janela ou uma tela para compartilhar.');
        }
        // Windows (loopback): além do vídeo, captura o áudio da placa de
        // som (enableLoopbackRecording). Com captureAudio nos parâmetros,
        // o som da tela vai junto com o vídeo. Se falhar (dispositivo sem
        // suporte), seguimos só com vídeo — sem derrubar a transmissão.
        const captureParams = ScreenCaptureParameters(
          captureAudio: true,
          captureMouseCursor: true,
          frameRate: 15,
        );
        final sourceId = source!.sourceId!;
        if (source.type ==
            ScreenCaptureSourceType.screencapturesourcetypeScreen) {
          await engine.startScreenCaptureByDisplayId(
            displayId: sourceId,
            regionRect: const Rectangle(x: 0, y: 0, width: 0, height: 0),
            captureParams: captureParams,
          );
        } else if (source.type ==
            ScreenCaptureSourceType.screencapturesourcetypeWindow) {
          await engine.startScreenCaptureByWindowId(
            windowId: sourceId,
            regionRect: const Rectangle(x: 0, y: 0, width: 0, height: 0),
            captureParams: captureParams,
          );
        } else {
          throw UnsupportedError('Esse tipo de compartilhamento não é aceito.');
        }
        if (!kIsWeb) {
          try {
            // Loopback de áudio do sistema (som da tela). No Windows, a
            // captura de tela do Agora é som da placa de som inteira.
            await engine.enableLoopbackRecording(enabled: true);
          } catch (e) {
            debugPrint('Loopback de áudio da tela indisponível: $e');
          }
        }
      } else {
        throw UnsupportedError(
          'Compartilhamento de tela não disponível nesta plataforma.',
        );
      }

      if (_screenUid != uid) {
        await engine.stopScreenCapture();
        throw StateError('A conexão de compartilhamento não está preparada.');
      }

      await _updateScreenPublishing(true);
      _screenCaptureActive = true;
      // Silencia o eco do próprio screenUid na conexão principal de voz
      // (a conexão de tela publica com outro uid; a principal o enxerga
      // como remoto). Reforço logo após o início da publicação.
      if (!kIsWeb) {
        try {
          await engine.muteRemoteAudioStream(uid: uid, mute: true);
          await engine.muteRemoteVideoStream(uid: uid, mute: true);
        } catch (e) {
          debugPrint('Não foi possível silenciar o eco do próprio compartilhamento: $e');
        }
      }
      if (kIsWeb) {
        // WEB: limita a qualidade DEPOIS da captura (startScreenCapture e
        // o publish já ocorreram), por chamadas separadas — NUNCA via
        // videoParams/ScreenCaptureParameters com dimensões no
        // startScreenCapture (isso quebrou a captura web antes). Cada
        // tentativa tem try/catch próprio; paramos na primeira que não
        // der erro.
        // 1) Cenário de captura de tela (prioriza fluidez/legibilidade):
        try {
          await engine.setScreenCaptureScenario(
              ScreenScenarioType.screenScenarioDocument);
          debugPrint('[VIDEO] web: setScreenCaptureScenario(Document) ok');
        } catch (e) {
          debugPrint('[VIDEO] web: setScreenCaptureScenario(Document) '
              'falhou: $e');
        }
        // 2) Configuração do ENCODER (independente do getDisplayMedia):
        try {
          await engine.setVideoEncoderConfiguration(
            const VideoEncoderConfiguration(
              dimensions: VideoDimensions(width: 1280, height: 720),
              frameRate: 15,
              bitrate: 1200,
              orientationMode: OrientationMode.orientationModeAdaptive,
              degradationPreference: DegradationPreference.maintainBalanced,
            ),
          );
          debugPrint('[VIDEO] web: setVideoEncoderConfiguration '
              '(1280x720, 15fps, 1200kbps) ok');
        } catch (e) {
          debugPrint('[VIDEO] web: setVideoEncoderConfiguration '
              'falhou: $e');
        }
        // No web, dá um tempinho pro primeiro frame da captura chegar antes
        // de renderizar o preview local, senão aparece o tile "sem nada".
        await Future.delayed(const Duration(milliseconds: 800));
      }
    } on AgoraRtcException catch (e) {
      await engine.stopScreenCapture();
      if (e.code == -1) {
        throw AgoraRtcException(
          code: -1,
          message: 'Não foi possível iniciar o compartilhamento de tela. '
              'Verifique se o navegador permitiu a captura de tela '
              '(Chrome ou Edge funcionam melhor no localhost).',
        );
      }
      rethrow;
    } catch (e) {
      await engine.stopScreenCapture();
      rethrow;
    }
  }

  /// Atualiza os parâmetros de captura de tela no ANDROID quando a
  /// orientação muda: as dimensões de codificação são um LIMITE máximo
  /// (largura >= altura em paisagem); em retrato, invertemos para o
  /// encoder acompanhar a nova proporção da captura.
  Future<void> updateScreenDimensionsForOrientation({
    required bool isPortrait,
    int maxWidth = 1280,
    int maxHeight = 720,
  }) async {
    final engine = _engine;
    if (engine == null || !_screenCaptureActive) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    // Em retrato, troque largura/altura para o encoder seguir a tela.
    final long = maxWidth >= maxHeight ? maxWidth : maxHeight;
    final short = maxWidth >= maxHeight ? maxHeight : maxWidth;
    final width = isPortrait ? short : long;
    final height = isPortrait ? long : short;
    try {
      await engine.updateScreenCapture(
        ScreenCaptureParameters2(
          captureAudio: true,
          captureVideo: true,
          videoParams: ScreenVideoParameters(
            dimensions: VideoDimensions(width: width, height: height),
            frameRate: 15,
          ),
        ),
      );
      debugPrint('[call] updateScreenCapture ${width}x$height '
          '(retrato=$isPortrait)');
    } catch (e) {
      debugPrint('updateScreenCapture falhou: $e');
    }
  }

  Future<void> stopScreenShare() async {
    final engine = _engine;
    if (engine == null || !_screenCaptureActive) return;
    await engine.stopScreenCapture();
    // Transmissão encerrada: libera o mute do screenUid (se algum dia
    // outro usuário legítimo usar esse uid, o áudio volta a tocar).
    if (!kIsWeb) {
      final screenUid = _screenUid;
      if (screenUid != null) {
        try {
          await engine.muteRemoteAudioStream(uid: screenUid, mute: false);
          await engine.muteRemoteVideoStream(uid: screenUid, mute: false);
        } catch (_) {}
      }
    }
    // Para o loopback junto com o compartilhamento (desktop).
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      try {
        await engine.enableLoopbackRecording(enabled: false);
      } catch (_) {}
    }
    await _updateScreenPublishing(false);
    _screenCaptureActive = false;
  }

  Future<void> _updateScreenPublishing(bool publish) async {
    final engine = _engine;
    final uid = _screenUid;
    final channelName = _screenChannelName;
    if (engine == null || uid == null || channelName == null) {
      throw StateError('A conexão de compartilhamento não está ativa.');
    }
    final options = ChannelMediaOptions(
      publishScreenTrack: publish,
      publishSecondaryScreenTrack: publish,
      publishScreenCaptureVideo: publish,
      // Publica o áudio capturado da tela junto com o vídeo.
      publishScreenCaptureAudio: publish,
      clientRoleType: ClientRoleType.clientRoleBroadcaster,
    );
    if (kIsWeb) {
      await engine.updateChannelMediaOptions(options);
    } else {
      await engine.updateChannelMediaOptionsEx(
        options: ChannelMediaOptions(
          autoSubscribeAudio: false,
          autoSubscribeVideo: false,
          publishMicrophoneTrack: false,
          publishCameraTrack: false,
          publishScreenTrack: publish,
          publishSecondaryScreenTrack: publish,
          publishScreenCaptureVideo: publish,
          // Idem: áudio da tela publicado enquanto a transmissão está
          // ativa; ao parar (publish=false), volta para false.
          publishScreenCaptureAudio: publish,
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
        ),
        connection: RtcConnection(channelId: channelName, localUid: uid),
      );
    }
  }

  Future<void> leaveChannel() async {
    final engine = _engine;
    if (engine == null) return;
    if (_screenCaptureActive) {
      try {
        await stopScreenShare();
      } catch (_) {
        // Segue: o objetivo agora é sair, não reportar falha de capture.
      }
    }
    try {
      await engine.leaveChannel();
    } catch (_) {}
    try {
      await engine.release();
    } catch (_) {}
    _engine = null;
    _screenUid = null;
    _screenCaptureActive = false;
    videoSizes.clear();
  }

  /// Widget de vídeo local, para colocar no seu grid de participantes.
  Widget localVideoView({bool screenShare = false}) {
    if (_engine == null) return const SizedBox.shrink();
    // Na WEB, o preview da tela compartilhada não usa AgoraVideoView: o iris
    // tentaria criar uma track de câmera (sourceType câmera) e falha com
    // "NotFoundError: Requested device not found" em máquinas sem câmera.
    // Mostramos um placeholder informativo no lugar.
    if (screenShare && kIsWeb) {
      return Container(
        color: const Color(0xFF18181C),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.screen_share,
                size: 40, color: Colors.white.withOpacity(0.7)),
            const SizedBox(height: 8),
            const Text(
              'Você está transmitindo sua tela',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      );
    }
    // No web, o stream de compartilhamento de tela É a track de vídeo
    // principal (getDisplayMedia substitui a câmera) — `videoSourceScreen`
    // não existe como fonte local lá, e o preview fica vazio. Por isso o
    // preview do próprio compartilhamento precisa renderizar como câmera.
    final useScreenSource = screenShare && !kIsWeb;
    return AgoraVideoView(
      controller: VideoViewController(
        rtcEngine: _engine!,
        canvas: VideoCanvas(
          uid: 0,
          sourceType: useScreenSource
              ? VideoSourceType.videoSourceScreen
              : VideoSourceType.videoSourceCamera,
          // renderMode removido como EXPERIMENTO: o renderModeFit foi
          // associado à transmissão do PC ficar PRETA na web. A proporção
          // (anti-esticado) fica por conta do AspectRatio na UI, guiado
          // pelo onVideoSizeChanged.
        ),
      ),
    );
  }

  /// Widget de vídeo remoto de um participante específico.
  ///
  /// IMPORTANTE (cross-platform): quem envia pela WEB publica o stream
  /// de tela como sourceType CAMERA (getDisplayMedia substitui a câmera);
  /// quem envia pelo ANDROID publica como SCREEN. Como não dá para saber
  /// a plataforma do remetente pelo uid, usamos `screenShare` para
  /// explicitar a fonte — a tela de call passa `screenShare: true` quando
  /// o remetente é Android e `false` quando é web. Para simplificar, no
  /// Android tentamos SCREEN primeiro (o caso comum do tablet) e a UI
  /// recua para CAMERA via preview fallback quando o stream não chega.
  Widget remoteVideoView(
    int uid,
    String channelName, {
    required int localUid,
    bool screenShare = false,
  }) {
    if (_engine == null) return const SizedBox.shrink();
    // EXPERIMENTO (quadro preto no Android): o stream remoto chega e é
    // decodificado (Decoding, render=~14fps), mas a SurfaceView não é
    // pintada dentro do layout do Flutter. Trocamos para a renderização
    // por textura do Flutter apenas fora da Web.
    return AgoraVideoView(
      controller: VideoViewController.remote(
        rtcEngine: _engine!,
        // Textura do Flutter: o quadro é pintado pelo pipeline de widgets,
        // em vez de uma platform view/SurfaceView sobreposta. Na Web os
        // dois parâmetros são ignorados (não existem no caminho web).
        useFlutterTexture: !kIsWeb,
        useAndroidSurfaceView: false,
        canvas: VideoCanvas(
          uid: uid,
          renderMode: RenderModeType.renderModeFit,
          // REMOTO: sem sourceType (especialmente no Android/desktop, onde
          // passá-lo deixava o quadro da transmissão do PC preto). Vídeo
          // remoto é identificado apenas por uid + connection. Na Web segue
          // como antes (transmissão do tablet para o PC funciona).
          sourceType: kIsWeb
              ? (screenShare
                  ? VideoSourceType.videoSourceScreen
                  : VideoSourceType.videoSourceCamera)
              : null,
        ),
        connection: RtcConnection(channelId: channelName, localUid: localUid),
      ),
    );
  }
}

// =========================================================================
// COMO INTEGRAR NA SUA VoiceCallScreen JÁ EXISTENTE
// =========================================================================
// 1. No initState() da VoiceCallScreen, crie `final _voiceService =
//    VoiceCallService();` e chame `_voiceService.joinChannel(...)`.
// 2. Nos callbacks `onUserJoined`/`onUserLeft`, dê `setState` para
//    adicionar/remover o `uid` de uma lista `List<int> _remoteUids`.
// 3. No GridView de participantes, troque o placeholder de avatar por
//    `_voiceService.remoteVideoView(uid, channelName)` para cada uid
//    remoto, e `_voiceService.localVideoView()` para o card "você".
// 4. No botão de mutar/câmera, chame `_voiceService.toggleMic(...)` /
//    `toggleCamera(...)` — a UI (ícone ficando branco/vermelho) você já
//    tem pronta no _CallActionButton.
// 5. No botão vermelho de desconectar, chame
//    `await _voiceService.leaveChannel();` ANTES de `Navigator.pop()`.
