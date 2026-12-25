/// Only a status returned by the server for the unchanged driver/trip
/// selection can be applied optimistically to the view. Uncertain responses
/// require readback, and stale responses must never affect another selection.
enum IntercityStatusResultKind { apply, refresh, ignore }

class IntercityStatusResult {
  final IntercityStatusResultKind kind;
  final String? status;
  const IntercityStatusResult(this.kind, [this.status]);
}

bool sameIntercityStatusSelection({
  required String requestId,
  required String? currentTripId,
  required String? requestDriverProfileId,
  required String? currentDriverProfileId,
  required String? requestDriverUserId,
  required String? currentDriverUserId,
  required bool currentIsIntercity,
}) =>
    requestId.isNotEmpty &&
    currentTripId == requestId &&
    requestDriverProfileId == currentDriverProfileId &&
    requestDriverUserId == currentDriverUserId &&
    currentIsIntercity;

IntercityStatusResult resolveIntercityStatus({
  required Object? response,
  required String requestId,
  required String? currentTripId,
  required String? requestDriverProfileId,
  required String? currentDriverProfileId,
  required String? requestDriverUserId,
  required String? currentDriverUserId,
  required bool currentIsIntercity,
}) {
  if (!sameIntercityStatusSelection(
      requestId: requestId,
      currentTripId: currentTripId,
      requestDriverProfileId: requestDriverProfileId,
      currentDriverProfileId: currentDriverProfileId,
      requestDriverUserId: requestDriverUserId,
      currentDriverUserId: currentDriverUserId,
      currentIsIntercity: currentIsIntercity)) {
    return const IntercityStatusResult(IntercityStatusResultKind.ignore);
  }
  if (response is! Map ||
      response['id'] != requestId ||
      requestDriverUserId == null ||
      requestDriverUserId.isEmpty ||
      response['selectedDriverId'] != requestDriverUserId) {
    return const IntercityStatusResult(IntercityStatusResultKind.refresh);
  }
  final state = response['status'] is String
      ? (response['status'] as String).toUpperCase()
      : '';
  const known = {
    'ACCEPTED',
    'DRIVER_ASSIGNED',
    'DRIVER_EN_ROUTE',
    'DRIVER_ARRIVED',
    'IN_PROGRESS',
    'COMPLETED',
    'CANCELLED',
  };
  if (!known.contains(state)) {
    return const IntercityStatusResult(IntercityStatusResultKind.refresh);
  }
  return IntercityStatusResult(IntercityStatusResultKind.apply, state);
}
