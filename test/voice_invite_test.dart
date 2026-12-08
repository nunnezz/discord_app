import 'package:cord_app/voice/voice_call_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('voice invites expire at their stored deadline', () {
    final now = DateTime.utc(2026, 11, 16, 12);

    expect(
      isVoiceInviteExpired(now.add(const Duration(hours: 24)), now: now),
      isFalse,
    );
    expect(
      isVoiceInviteExpired(now, now: now),
      isTrue,
    );
  });

  test('extracts the server id before the voice channel name', () {
    expect(
      serverIdFromVoiceRoomId('server-id::Sala::de::Voz'),
      'server-id',
    );
  });

  test('returns null when a room id has no server separator', () {
    expect(serverIdFromVoiceRoomId('invalid-room-id'), isNull);
  });

  test('builds and parses invites without losing room or channel separators',
      () {
    final message = buildVoiceInviteMessage(
      roomId: 'server-id::Sala::de::Voz',
      channelName: 'Sala::Principal',
    );

    expect(
      parseVoiceInviteMessage(message),
      (roomId: 'server-id::Sala::de::Voz', channelName: 'Sala::Principal'),
    );
  });

  test('rejects malformed voice invite messages', () {
    expect(parseVoiceInviteMessage('VOICE_CALL_INVITE::invalid'), isNull);
  });

  test('continues to parse existing unescaped invites', () {
    expect(
      parseVoiceInviteMessage(
        'VOICE_CALL_INVITE::default::Sala Geral::Sala Global',
      ),
      (roomId: 'default::Sala Geral', channelName: 'Sala Global'),
    );
  });
}
