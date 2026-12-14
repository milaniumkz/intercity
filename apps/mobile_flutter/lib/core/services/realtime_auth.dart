import '../api/api_client.dart';
import '../api/review_demo.dart';

/// A reconnect may occur long after the saved access token expired. Validate
/// it through the normal refresh/recovery flow before opening a raw SSE client.
Future<String?> realtimeAccessToken({ApiClient? api}) async {
  if (ReviewDemo.active.value) return null;
  final client = api ?? ApiClient();
  try {
    final saved = await client.getAccessToken();
    if (saved == null || saved.isEmpty) return null;
    await client.get('/me');
    return await client.getAccessToken();
  } catch (_) {
    // Offline is retryable; credentials are managed only by ApiClient.
    return null;
  }
}
