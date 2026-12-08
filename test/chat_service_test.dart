import 'package:cord_app/services/chat_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only admins can send in the global announcements channel', () {
    expect(
      ChatService.canSendToChannel(
        channel: ChatService.globalAnnouncementsChannel,
        serverId: ChatService.builtInServerId,
        isAdmin: false,
      ),
      isFalse,
    );
    expect(
      ChatService.canSendToChannel(
        channel: ChatService.globalAnnouncementsChannel,
        serverId: ChatService.builtInServerId,
        isAdmin: true,
      ),
      isTrue,
    );
  });

  test('other channels remain writable by non-admins', () {
    expect(
      ChatService.canSendToChannel(
        channel: 'geral',
        serverId: ChatService.builtInServerId,
        isAdmin: false,
      ),
      isTrue,
    );
    expect(
      ChatService.canSendToChannel(
        channel: ChatService.globalAnnouncementsChannel,
        serverId: 'another-server',
        isAdmin: false,
      ),
      isTrue,
    );
  });
}
