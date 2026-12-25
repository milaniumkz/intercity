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

const _activeIntercityStatusRank = {
  'ACCEPTED': 0,
  'DRIVER_ASSIGNED': 0,
  'DRIVER_EN_ROUTE': 1,
  'DRIVER_ARRIVED': 2,
  'IN_PROGRESS': 3,
};

/// A delayed snapshot can arrive after a newer committed state even when its
/// read was issued later. Do not regress a known state for the same request.
bool intercityStatusWouldRegress(Object? current, Object? incoming) {
  final from = current?.toString().toUpperCase();
  final to = incoming?.toString().toUpperCase();
  if (from == null || to == null || from == to) return false;
  if (from == 'COMPLETED' || from == 'CANCELLED') return true;
  final prior = _activeIntercityStatusRank[from];
  final next = _activeIntercityStatusRank[to];
  return prior != null && next != null && next < prior;
}
