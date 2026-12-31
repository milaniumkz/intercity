/// Route only a known, typed trip. City and marketplace IDs share the same
/// identifier format, so an ID alone cannot select the correct API endpoint.
String? passengerTripRoute(
  Object? id,
  Object? type, {
  bool chat = false,
  String? chatMessageId,
}) {
  if (id is! String || id.isEmpty) return null;
  final prefix = switch (type) {
    'CITY' => '/order/searching/',
    'INTERCITY' => '/market/request/',
    _ => null,
  };
  if (prefix == null) return null;
  final path = '$prefix${Uri.encodeComponent(id)}';
  if (!chat) return path;
  final query = Uri(
    queryParameters: {
      'chat': '1',
      if (chatMessageId != null && chatMessageId.isNotEmpty)
        'chatMessageId': chatMessageId,
    },
  ).query;
  return '$path?$query';
}

/// A 404 of an old city detail is recoverable only when the authenticated
/// active-order response identifies this exact marketplace trip.
String? recoverStaleCityTrip(Object? active, String staleId, {Uri? source}) {
  if (active is! Map ||
      active['type'] != 'INTERCITY' ||
      active['id'] != staleId ||
      ['COMPLETED', 'CANCELLED'].contains(active['status'])) {
    return null;
  }
  return passengerTripRoute(
    staleId,
    'INTERCITY',
    chat: source?.queryParameters['chat'] == '1',
    chatMessageId: source?.queryParameters['chatMessageId'],
  );
}

/// Rebuild typed chat routes from the payload, not a stale route string.
String? typedChatNoticeRoute(Map<String, dynamic> payload) {
  final kind = payload['kind'];
  final id = payload['orderId'];
  final messageId = payload['messageId'];
  if (id is! String ||
      id.isEmpty ||
      messageId is! String ||
      messageId.isEmpty ||
      !['CITY', 'INTERCITY'].contains(kind)) {
    return null;
  }
  if (payload['recipientRole'] == 'DRIVER') {
    return Uri(
      path: '/driver/home',
      queryParameters: {
        kind == 'INTERCITY' ? 'intercityRequestId' : 'orderId': id,
        'chat': '1',
        'chatMessageId': messageId,
      },
    ).toString();
  }
  // Older payloads omit recipientRole for passengers; an explicit unexpected
  // role must not take them into a passenger screen.
  if (payload['recipientRole'] != null &&
      payload['recipientRole'] != 'PASSENGER') {
    return null;
  }
  return passengerTripRoute(id, kind, chat: true, chatMessageId: messageId);
}
