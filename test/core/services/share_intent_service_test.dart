import 'package:el_saver/src/core/services/share_intent_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ShareIntentService.extractUrl', () {
    test('returns null for null, empty, or plain text without URL', () {
      expect(ShareIntentService.extractUrl(null), isNull);
      expect(ShareIntentService.extractUrl('   '), isNull);
      expect(ShareIntentService.extractUrl('Cek video lucu ini!'), isNull);
    });

    test('extracts clean TikTok, Instagram, YouTube, and X URLs from captions', () {
      expect(
        ShareIntentService.extractUrl(
          'Lihat video ini di TikTok: https://vt.tiktok.com/ZSYabc123/!',
        ),
        'https://vt.tiktok.com/ZSYabc123/',
      );
      expect(
        ShareIntentService.extractUrl(
          '(https://www.instagram.com/reel/C8xyz123/?igsh=abc)',
        ),
        'https://www.instagram.com/reel/C8xyz123/?igsh=abc',
      );
      expect(
        ShareIntentService.extractUrl(
          'https://youtu.be/dQw4w9WgXcQ?si=123.',
        ),
        'https://youtu.be/dQw4w9WgXcQ?si=123',
      );
      expect(
        ShareIntentService.extractUrl(
          'https://x.com/user/status/1234567890,',
        ),
        'https://x.com/user/status/1234567890',
      );
    });
  });
}
