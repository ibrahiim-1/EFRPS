/// One HTTP exchange. Redirects are not followed by the adapter.
class PushBridgeRequest {
  const PushBridgeRequest({
    required this.url,
    required this.headers,
    required this.body,
    required this.timeout,
    required this.maxResponseBytes,
  });

  final Uri url;
  final Map<String, String> headers;
  final List<int> body;
  final Duration timeout;
  final int maxResponseBytes;
}

class PushBridgeResponse {
  const PushBridgeResponse({
    required this.statusCode,
    required this.bodyBytes,
    required this.redirected,
  });

  final int statusCode;
  final List<int> bodyBytes;
  final bool redirected;
}

/// Injectable HTTP transport. The dedicated client is IoPushBridgeTransport.
abstract class PushBridgeTransport {
  Future<PushBridgeResponse> send(PushBridgeRequest request);
}
