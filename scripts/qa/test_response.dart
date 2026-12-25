import 'trip_status_response.dart';
void main() {
  int passed=0;
  void verify(String name,TripStatusResult actual,TripStatusResultKind kind,
      [String? expected]) {
    if(actual.kind!=kind || actual.status!=expected) {
      throw StateError('$name: ${actual.kind}, ${actual.status}');
    }
    print('PASS $name');passed++;
  }
  TripStatusResult decide(Object? response,{String? current='trip',String? profile='profile',bool intercity=true}) =>
    resolveIntercityStatus(response:response,requestId:'trip',currentTripId:current,
      requestDriverProfileId:'profile',currentDriverProfileId:profile,requestDriverUserId:'driver',currentIsIntercity:intercity);
  Map<String,dynamic> row(String state,{String id='trip',String driver='driver'})=>{'id':id,'status':state,'selectedDriverId':driver};
  verify('actual same-target state',decide(row('DRIVER_EN_ROUTE')),TripStatusResultKind.apply,'DRIVER_EN_ROUTE');
  verify('actual terminal cancellation instead of optimistic target',decide(row('CANCELLED')),TripStatusResultKind.apply,'CANCELLED');
  verify('actual terminal completion',decide(row('COMPLETED')),TripStatusResultKind.apply,'COMPLETED');
  verify('request mismatch',decide(row('IN_PROGRESS',id:'wrong')),TripStatusResultKind.refresh);
  verify('driver mismatch',decide(row('DRIVER_ARRIVED',driver:'wrong')),TripStatusResultKind.refresh);
  verify('trip switched while waiting',decide(row('CANCELLED'),current:'other'),TripStatusResultKind.ignore);
  verify('profile switched while waiting',decide(row('CANCELLED'),profile:'other'),TripStatusResultKind.ignore);
  verify('city trip selected while waiting',decide(row('COMPLETED'),intercity:false),TripStatusResultKind.ignore);
  verify('unrecognized response state',decide(row('OPEN')),TripStatusResultKind.refresh);
  verify('malformed response triggers readback',decide(null),TripStatusResultKind.refresh);
  verify('missing driver ownership data triggers readback',decide({'id':'trip','status':'DRIVER_ARRIVED'}),TripStatusResultKind.refresh);
  print('$passed passed');
}
