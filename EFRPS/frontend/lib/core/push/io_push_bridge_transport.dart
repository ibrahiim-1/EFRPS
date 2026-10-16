import 'dart:async';
import 'dart:io';

import 'push_bridge_transport.dart';
import 'push_registration_failure.dart';

/// Loopback HTTP client with one total deadline for the whole exchange.
///
/// The deadline closes the client. It is not an inactivity timeout, so a
/// body that keeps trickling still expires. Redirects return as soon as the
/// status is known and do not wait for a body. Closing the client cannot
/// undo a request the server has already accepted.
class IoPushBridgeTransport implements PushBridgeTransport {
  const IoPushBridgeTransport();

  @override
  Future<PushBridgeResponse> send(PushBridgeRequest request) {
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.connectionTimeout = request.timeout;
    final result = Completer<PushBridgeResponse>();
    final deadline = DateTime.now().add(request.timeout);
    var timedOut = false;
    HttpClientRequest? activeRequest;
    Timer? timer;
    timer = Timer(request.timeout, () {
      timedOut = true;
      final pending = activeRequest;
      if (pending != null) {
        try {
          pending.abort(
            const PushRegistrationFailure(PushRegistrationFailureCode.timeout),
          );
        } catch (_) {}
      }
      client.close(force: true);
      if (!result.isCompleted) {
        result.completeError(
          const PushRegistrationFailure(PushRegistrationFailureCode.timeout),
        );
      }
    });

    unawaited(() async {
      try {
        final ioRequest = await client.postUrl(request.url);
        activeRequest = ioRequest;
        if (result.isCompleted) {
          return;
        }
        ioRequest.followRedirects = false;
        ioRequest.maxRedirects = 0;
        request.headers.forEach(ioRequest.headers.set);
        ioRequest.contentLength = request.body.length;
        if (result.isCompleted) {
          return;
        }
        ioRequest.add(request.body);
        if (result.isCompleted) {
          return;
        }
        final ioResponse = await ioRequest.close();
        if (result.isCompleted) {
          return;
        }
        final redirected =
            ioResponse.isRedirect ||
            (ioResponse.statusCode >= 300 && ioResponse.statusCode < 400);
        if (redirected) {
          client.close(force: true);
          if (!result.isCompleted) {
            result.complete(
              PushBridgeResponse(
                statusCode: ioResponse.statusCode,
                bodyBytes: const <int>[],
                redirected: true,
              ),
            );
          }
          return;
        }
        final bytes = <int>[];
        await for (final chunk in ioResponse) {
          if (result.isCompleted) {
            return;
          }
          if (bytes.length + chunk.length > request.maxResponseBytes) {
            client.close(force: true);
            if (!result.isCompleted) {
              result.completeError(
                const PushRegistrationFailure(
                  PushRegistrationFailureCode.malformedResponse,
                ),
              );
            }
            return;
          }
          bytes.addAll(chunk);
        }
        if (result.isCompleted) {
          return;
        }
        result.complete(
          PushBridgeResponse(
            statusCode: ioResponse.statusCode,
            bodyBytes: bytes,
            redirected: false,
          ),
        );
      } catch (_) {
        if (result.isCompleted) {
          return;
        }
        final expired = timedOut || !DateTime.now().isBefore(deadline);
        result.completeError(
          expired
              ? const PushRegistrationFailure(
                  PushRegistrationFailureCode.timeout,
                )
              : const PushRegistrationFailure(
                  PushRegistrationFailureCode.unavailable,
                ),
        );
      } finally {
        timer?.cancel();
        client.close(force: true);
      }
    }());

    return result.future;
  }
}
