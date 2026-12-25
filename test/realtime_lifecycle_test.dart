import 'package:cord_app/services/realtime_lifecycle_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('active calls retain the Realtime connection until every call ends', () {
    final service = RealtimeLifecycleService.instance;
    expect(service.hasActiveVoiceCall, isFalse);

    service.retainVoiceCallConnection();
    service.retainVoiceCallConnection();
    expect(service.hasActiveVoiceCall, isTrue);

    service.releaseVoiceCallConnection();
    expect(service.hasActiveVoiceCall, isTrue);

    service.releaseVoiceCallConnection();
    service.releaseVoiceCallConnection();
    expect(service.hasActiveVoiceCall, isFalse);
  });
}
