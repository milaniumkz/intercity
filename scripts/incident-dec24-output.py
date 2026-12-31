import sys,re
ROUTES={"POST /api/orders":"trips","GET /api/orders/my":"trips","GET /api/orders/active":"trips","GET /api/orders/:id":"trips","POST /api/orders/:id/offers":"trips","POST /api/orders/offers/:offerId/accept":"trip_status","POST /api/orders/:id/cancel":"trip_status","POST /api/orders/:id/status":"trip_status","PATCH /api/orders/:id/status":"trip_status","POST /api/intercity/requests":"trips","GET /api/intercity/requests/open":"trips","GET /api/intercity/requests/my":"trips","GET /api/intercity/requests/:id":"trips","POST /api/intercity/requests/:id/offers":"trips","POST /api/intercity/requests/:id/accept-passenger-price":"trip_status","POST /api/intercity/offers/:offerId/accept":"trip_status","POST /api/intercity/requests/:id/status":"trip_status","POST /api/intercity/requests/:id/cancel":"trip_status","GET /api/driver/intercity/active":"trips","GET /api/driver/orders/nearby":"trips","GET /api/driver/orders/active":"trips","GET /api/driver/orders/auction":"trips","GET /api/driver/intercity/matching":"trips","POST /api/driver/orders/:id/accept":"trip_status","POST /api/driver/orders/:id/reject":"trip_status"}
REASONS=set(["invalid_status","invalid_transition","concurrent_status","passenger_active","accepted_offer_price","active_driver_order","invalid_route_points","invalid_price","stale_price","stale_time","not_available","driver_guard","driver_offline","driver_activity_blocked","driver_activity_zero","insufficient_seats","insufficient_balance","invalid_request","invalid_departure","terminal","duplicate_offer","self_offer","price_rule","top_priority","tariff_configuration","missing_reason","unclassified"])
WINDOWS={"w1","w2","w3"}
NOTIFICATION_WINDOWS={"n1","n2","n3","n4","n5","n6","n7"}
NOTIFICATION_ROUTES={"POST /api/auth/push-token","POST /api/admin/attention/push-subscribe","POST /api/admin/attention/native-push","POST /api/technical/native-push","POST /api/technical/push","GET /api/technical/notifications"}
NOTIFICATION_REASONS={"technical_session_required","temporary_password_expired","auth_rejected","missing_reason","unclassified"}
rows=[]
try:
 for line in sys.stdin:
  p=line.rstrip("\n").split("\t")
  if p[0]=="G":
   if len(p)!=11:raise ValueError()
   _,w,component,route,reason,*values=p
   if w not in WINDOWS or ROUTES.get(route)!=component or reason not in REASONS:raise ValueError()
   if not all(re.fullmatch("[0-9]{1,8}",v) for v in values):raise ValueError()
   n,distinct,linked,prior,aborted,later=map(int,values)
   if n<1 or distinct>n or linked>n or max(prior,aborted,later)>linked:raise ValueError()
  elif p[0] in {"C","D"}:
   if len(p)!=13:raise ValueError()
   _,w,component,route,reason,*values=p
   allowed=({"active_order_exists","duplicate_intercity_departure","missing_reason","unclassified"} if p[0]=="C" else {"order_missing","request_missing","request_missing_or_closed","offer_missing","driver_profile_missing","route_missing","account_removed","link_unavailable","missing_reason","unclassified"})
   if w not in {"w2","w3"} or ROUTES.get(route)!=component or reason not in allowed:raise ValueError()
   if not all(re.fullmatch("[0-9]{1,8}",v) for v in values):raise ValueError()
   n,linked,object_linked,prior,later,later_obj,city_detail,intercity_detail=map(int,values)
   if n<1 or linked>n or object_linked>linked or max(prior,later,city_detail,intercity_detail)>linked or later_obj>min(later,object_linked):raise ValueError()
  elif p[0]=="X":
   if len(p)!=11 or p[1]!="w3" or not all(re.fullmatch("[0-9]{1,8}",v) for v in p[2:]):raise ValueError()
   n,objects,actors,city,intercity,neither,prior_city,prior_intercity,later_intercity=map(int,p[2:])
   if n<1 or max(objects,actors,city,intercity,neither,prior_city,prior_intercity,later_intercity)>n or city+neither>n or intercity+neither>n or city+intercity+neither<n:raise ValueError()
  elif p[0]=="N":
   if len(p)!=11:raise ValueError()
   _,w,route,reason,*values=p
   if w not in NOTIFICATION_WINDOWS or route not in NOTIFICATION_ROUTES or reason not in NOTIFICATION_REASONS:raise ValueError()
   if not all(re.fullmatch("[0-9]{1,8}",v) for v in values):raise ValueError()
   n,linked,prior,later,refresh,any_later,any_refresh=map(int,values)
   if n<1 or linked>n or max(prior,later,refresh)>linked or any_later>n or any_refresh>n or later>any_later or refresh>any_refresh:raise ValueError()
  elif p[0]=="V":
   if len(p)!=4 or p[1] not in WINDOWS or not re.fullmatch("(?:[0-9a-f]{40}|unknown)",p[2]) or not re.fullmatch("[0-9]{1,8}",p[3]):raise ValueError()
  elif p[0]=="R":
   if len(p)!=3 or p[1] not in {"current","backend"} or not re.fullmatch("(?:[0-9a-f]{40}|unknown)",p[2]):raise ValueError()
  else:raise ValueError()
  rows.append(line.rstrip("\n"))
  if len(rows)>2000:raise ValueError()
 if {p.split("\t")[1] for p in rows if p.startswith("V\t")}!=WINDOWS:raise ValueError()
except (ValueError,IndexError):
 print("Aggregate validation failed",file=sys.stderr)
 sys.exit(1)
print("\n".join(rows))
