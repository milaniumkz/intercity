/// Proposed pure response boundary for the InterCity driver status UI.
/// No actions are implied by refresh/ignore; callers must only read the
/// currently selected request and never retry a transition automatically.
enum TripStatusResultKind { apply, refresh, ignore }
class TripStatusResult {
  final TripStatusResultKind kind;
  final String? status;
  const TripStatusResult(this.kind, [this.status]);
}

TripStatusResult resolveIntercityStatus({
  required Object? response,
  required String requestId,
  required String? currentTripId,
  required String? requestDriverProfileId,
  required String? currentDriverProfileId,
  required String? requestDriverUserId,
  required bool currentIsIntercity,
}) {
  if (requestId.isEmpty || currentTripId != requestId ||
      requestDriverProfileId != currentDriverProfileId || !currentIsIntercity) {
    return const TripStatusResult(TripStatusResultKind.ignore);
  }
  if (response is! Map || response['id'] != requestId ||
      (requestDriverUserId != null &&
          response['selectedDriverId'] != requestDriverUserId)) {
    return const TripStatusResult(TripStatusResultKind.refresh);
  }
  final state = (response['status'] is String)
      ? (response['status'] as String).toUpperCase()
      : '';
  const known = {'ACCEPTED', 'DRIVER_ASSIGNED', 'DRIVER_EN_ROUTE',
    'DRIVER_ARRIVED', 'IN_PROGRESS', 'COMPLETED', 'CANCELLED'};
  if (!known.contains(state)) {
    return const TripStatusResult(TripStatusResultKind.refresh);
  }
  return TripStatusResult(TripStatusResultKind.apply, state);
}
