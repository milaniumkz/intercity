BEGIN READ ONLY;
SET LOCAL statement_timeout='15s';
SET LOCAL TIME ZONE 'UTC';
WITH windows(w,lo,hi) AS (VALUES ('w1',timestamp '2026-12-30 15:00:00',timestamp '2026-12-30 16:00:00'),
('w2',timestamp '2026-12-30 16:00:00',timestamp '2026-12-30 16:30:00'),
('w3',timestamp '2026-12-30 16:30:00',timestamp '2026-12-30 17:00:00')),
routes(action,component) AS (VALUES ('POST /api/orders','trips'),
('GET /api/orders/my','trips'),
('GET /api/orders/active','trips'),
('GET /api/orders/:id','trips'),
('POST /api/orders/:id/offers','trips'),
('POST /api/orders/offers/:offerId/accept','trip_status'),
('POST /api/orders/:id/cancel','trip_status'),
('POST /api/orders/:id/status','trip_status'),
('PATCH /api/orders/:id/status','trip_status'),
('POST /api/intercity/requests','trips'),
('GET /api/intercity/requests/open','trips'),
('GET /api/intercity/requests/my','trips'),
('GET /api/intercity/requests/:id','trips'),
('POST /api/intercity/requests/:id/offers','trips'),
('POST /api/intercity/requests/:id/accept-passenger-price','trip_status'),
('POST /api/intercity/offers/:offerId/accept','trip_status'),
('POST /api/intercity/requests/:id/status','trip_status'),
('POST /api/intercity/requests/:id/cancel','trip_status'),
('GET /api/driver/intercity/active','trips'),
('GET /api/driver/orders/nearby','trips'),
('GET /api/driver/orders/active','trips'),
('GET /api/driver/orders/auction','trips'),
('GET /api/driver/intercity/matching','trips'),
('POST /api/driver/orders/:id/accept','trip_status'),
('POST /api/driver/orders/:id/reject','trip_status')),
failures AS (
SELECT w.w,w.lo,w.hi,e.at,e.action,e."objectId" AS obj,e."userId" AS actor,r.component,
CASE WHEN e.message IN ('Invalid intercity request status') THEN 'invalid_status'
WHEN e.message IN ('Invalid intercity request status transition','Invalid status transition to DRIVER_ARRIVED','Invalid status transition to IN_PROGRESS','Invalid status transition to COMPLETED') THEN 'invalid_transition'
WHEN e.message IN ('Request status changed. Refresh the request.','Order status changed. Refresh the order.') THEN 'concurrent_status'
WHEN e.message IN ('У пассажира уже есть текущая поездка. Начать эту поездку можно после её завершения.') THEN 'passenger_active'
WHEN e.message IN ('Не удалось подтвердить согласованную стоимость поездки') THEN 'accepted_offer_price'
WHEN e.message IN ('У водителя уже есть активный заказ','У вас уже есть активный заказ','Следующий заказ откроется после завершения текущей поездки') THEN 'active_driver_order'
WHEN e.message IN ('From and to locations are required','Invalid coordinates','Укажите обе координаты города','Укажите город отправления и город назначения','Города маршрута должны отличаться') THEN 'invalid_route_points'
WHEN e.message IN ('Offer price must be valid','Укажите корректную цену без торга','Укажите желаемую цену заказа','Укажите желаемую цену поездки','Укажите цену предложения','Некорректная цена поездки','Unable to calculate order price') THEN 'invalid_price'
WHEN e.message IN ('Цена или условия заказа изменились. Обновите заявку','Цена предложения изменилась. Обновите заказ','Цена пассажира изменилась','Цена этой заявки уже не может быть изменена','Цена этого заказа уже не может быть изменена') THEN 'stale_price'
WHEN e.message IN ('Время отправления изменилось. Обновите предложение','Время предложения истекло. Выберите актуальное предложение','Время предложения истекло','Время отправления уже прошло','Время ответа истекло или заказ предложен другому водителю','Время ответа истекло') THEN 'stale_time'
WHEN e.message IN ('Этот заказ уже принят другим водителем или закрыт','Заявка уже закрыта','Заказ уже принят или закрыт','Предложение уже отклонено или недоступно','Предложение уже недоступно','Аукционная заявка недоступна','Заказ уже недоступен','Order not available','Order already assigned','Водитель уже недоступен','Водитель уже недоступен для следующего заказа','Маршрут водителя больше не подходит к заявке','Это предложение больше не в радиусе 1 км') THEN 'not_available'
WHEN e.action='GET /api/driver/orders/nearby' AND e.message='Driver is not online' THEN 'driver_offline'
WHEN e.action='GET /api/driver/orders/nearby' AND e.message='Driver temporarily blocked due to low activity' THEN 'driver_activity_blocked'
WHEN e.action='GET /api/driver/orders/nearby' AND e.message='Driver activity is zero' THEN 'driver_activity_zero'
WHEN e.message IN ('Водителю нужен активный одобренный профиль и включённый режим этого заказа','Водитель больше не принимает этот тип заказа','Driver profile not approved','Профиль водителя заблокирован','Driver temporarily blocked due to low activity','Driver is not online','Driver activity is zero','Включите нужный режим приёма заказов в профиле','Выйдите на линию для отправки предложения','Для аукциона отправьте своё предложение цены','Для работы в Казахстане подтвердите налоговый статус в профиле') THEN 'driver_guard'
WHEN e.message IN ('Seats must be valid','Недостаточно свободных мест на этом маршруте','Нет подходящего маршрута на выбранную дату отправления','Нет подходящего маршрута со свободными местами') THEN 'insufficient_seats'
WHEN e.message IN ('Недостаточно средств на балансе для комиссии','Недостаточно средств на балансе для отклика на межгород. Пополните кошелёк.','У выбранного водителя недостаточно средств на балансе для принятия межгородской заявки.','Пополните основной баланс для удержания социальных платежей за прошлые поездки') THEN 'insufficient_balance'
WHEN e.message IN ('Invalid request type','This endpoint only supports city orders','Order mode does not match request type','Bonuses are not available for delivery','Укажите корректный вес груза','Delivery item description is required','Укажите описание груза','Для расчёта тарифа необходимо указать вес груза','Переводы Kaspi и Halyk доступны для поездок в тенге','Для оплаты ВТБ отключите оплату бонусами') THEN 'invalid_request'
WHEN e.message IN ('Предложите будущее время отправления для межгорода','Предложите другое время в день поездки','Выберите будущую дату и время подачи грузового транспорта','Укажите будущую дату и время отправления') THEN 'invalid_departure'
WHEN e.message IN ('Завершённую поездку нельзя отменить','Начатую или завершённую поездку нельзя отменить','Order already completed or cancelled','Завершённую или отменённую оплаченную поездку нельзя возобновить','Начатую поездку нельзя отменить') THEN 'terminal'
WHEN e.message IN ('Вы уже ответили на этот аукцион') THEN 'duplicate_offer'
WHEN e.message IN ('Нельзя откликнуться на свой заказ','Not your order') THEN 'self_offer'
WHEN e.message IN ('Без торга: укажите цену пассажира','Пассажир не указал цену. Отправьте своё предложение','Для приглашения нужна открытая заявка с вашей ценой') THEN 'price_rule'
WHEN e.message IN ('Заказ сначала предложен водителю в топе. Повторите после окончания первого доступа') THEN 'top_priority'
WHEN e.message IN ('Некорректная настройка комиссии. Обратитесь в поддержку','Для города не настроен тариф','Грузовой тариф для страны отправления не настроен. Обратитесь в поддержку','Грузовой тариф настроен некорректно. Обратитесь в поддержку') THEN 'tariff_configuration'
WHEN e.action='POST /api/intercity/requests/:id/offers' AND e.message='Дождитесь ответа на предыдущее предложение или отзовите его' THEN 'driver_guard'
WHEN e.message IS NULL THEN 'missing_reason' ELSE 'unclassified' END reason
FROM windows w JOIN public."TechEvent" e ON e.at>=w.lo AND e.at<w.hi
JOIN routes r ON r.action=e.action
WHERE e.stage='FINISH' AND e.status=400
),
lineage AS (
SELECT f.*,
EXISTS (SELECT 1 FROM public."TechEvent" p WHERE f.obj IS NOT NULL AND f.actor IS NOT NULL AND p."objectId"=f.obj AND p."userId"=f.actor AND p.action=f.action AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299 AND p.at<f.at AND p.at>=f.at-interval '30 minutes') prior_success,
EXISTS (SELECT 1 FROM public."TechEvent" p WHERE f.obj IS NOT NULL AND f.actor IS NOT NULL AND p."objectId"=f.obj AND p."userId"=f.actor AND p.action=f.action AND p.stage='ABORTED' AND p.at<f.at AND p.at>=f.at-interval '30 minutes') prior_aborted,
EXISTS (SELECT 1 FROM public."TechEvent" p WHERE f.obj IS NOT NULL AND f.actor IS NOT NULL AND p."objectId"=f.obj AND p."userId"=f.actor AND p.action=f.action AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299 AND p.at>f.at AND p.at<=f.at+interval '30 minutes') later_success
FROM failures f
)
SELECT 'G',w,component,action,reason,count(*),count(DISTINCT obj),
count(*) FILTER (WHERE actor IS NOT NULL AND obj IS NOT NULL),
count(*) FILTER (WHERE prior_success),count(*) FILTER (WHERE prior_aborted),count(*) FILTER (WHERE later_success)
FROM lineage GROUP BY w,component,action,reason ORDER BY w,component,action,reason;
WITH windows(w,lo,hi) AS (VALUES ('w1',timestamp '2026-12-30 15:00:00',timestamp '2026-12-30 16:00:00'),
('w2',timestamp '2026-12-30 16:00:00',timestamp '2026-12-30 16:30:00'),
('w3',timestamp '2026-12-30 16:30:00',timestamp '2026-12-30 17:00:00'))
SELECT 'V',w,COALESCE((SELECT CASE WHEN version ~ '^[0-9a-f]{40}$' THEN version ELSE 'unknown' END FROM public."TechReport" WHERE kind='DEPLOYMENT' AND status='SUCCESS' AND at<=lo ORDER BY at DESC LIMIT 1),'unknown'),
(SELECT count(*) FROM public."TechReport" WHERE kind='DEPLOYMENT' AND status='SUCCESS' AND at>lo AND at<hi)
FROM windows ORDER BY w;
-- Only the six notification routes used by the approved morning report.
-- Authenticated user or technical account linkage stays inside PostgreSQL.
WITH windows(w,lo,hi) AS (VALUES
('n1',timestamp '2026-12-30 04:00:00',timestamp '2026-12-30 05:00:00'),
('n2',timestamp '2026-12-30 05:00:00',timestamp '2026-12-30 06:00:00'),
('n3',timestamp '2026-12-30 10:00:00',timestamp '2026-12-30 11:00:00'),
('n4',timestamp '2026-12-30 11:00:00',timestamp '2026-12-30 12:00:00'),
('n5',timestamp '2026-12-30 15:00:00',timestamp '2026-12-30 16:00:00'),
('n6',timestamp '2026-12-31 02:00:00',timestamp '2026-12-31 03:00:00'),
('n7',timestamp '2026-12-31 03:00:00',timestamp '2026-12-31 03:22:42'))
,routes(action) AS (VALUES
('POST /api/auth/push-token'),
('POST /api/admin/attention/push-subscribe'),
('POST /api/admin/attention/native-push'),
('POST /api/technical/native-push'),
('POST /api/technical/push'),
('GET /api/technical/notifications')),
failures AS (
SELECT w.w,e.at,e.action,e."userId" AS uid,e."actorId" AS aid,
CASE WHEN e.message='Войдите в техническую панель' THEN 'technical_session_required'
WHEN e.message='Срок временного пароля истёк' THEN 'temporary_password_expired'
WHEN e.message='Unauthorized' THEN 'auth_rejected'
WHEN e.message IS NULL THEN 'missing_reason'
ELSE 'unclassified' END AS reason
FROM windows w JOIN public."TechEvent" e ON e.at>=w.lo AND e.at<w.hi
JOIN routes r ON r.action=e.action
WHERE e.stage='FINISH' AND e.status=401
),
lineage AS (
SELECT f.*,
EXISTS (SELECT 1 FROM public."TechEvent" p
WHERE ((f.uid IS NOT NULL AND p."userId"=f.uid) OR
(f.aid IS NOT NULL AND p."actorId"=f.aid))
AND p.action=f.action AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299
AND p.at<f.at AND p.at>=f.at-interval '30 minutes') prior_success,
EXISTS (SELECT 1 FROM public."TechEvent" p
WHERE ((f.uid IS NOT NULL AND p."userId"=f.uid) OR
(f.aid IS NOT NULL AND p."actorId"=f.aid))
AND p.action=f.action AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299
AND p.at>f.at AND p.at<=f.at+interval '30 minutes') later_success,
EXISTS (SELECT 1 FROM public."TechEvent" p
WHERE f.uid IS NOT NULL AND p."userId"=f.uid
AND p.action='POST /api/auth/refresh' AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299
AND p.at>f.at AND p.at<=f.at+interval '30 minutes') linked_refresh,
EXISTS (SELECT 1 FROM public."TechEvent" p
WHERE p.action=f.action AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299
AND p.at>f.at AND p.at<=f.at+interval '30 minutes') any_route_success,
EXISTS (SELECT 1 FROM public."TechEvent" p
WHERE p.action='POST /api/auth/refresh' AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299
AND p.at>f.at AND p.at<=f.at+interval '30 minutes') any_refresh
FROM failures f)
SELECT 'N',w,action,reason,count(*),count(*) FILTER (WHERE uid IS NOT NULL OR aid IS NOT NULL),
count(*) FILTER (WHERE prior_success),count(*) FILTER (WHERE later_success),
count(*) FILTER (WHERE linked_refresh),count(*) FILTER (WHERE any_route_success),
count(*) FILTER (WHERE any_refresh)
FROM lineage GROUP BY w,action,reason ORDER BY w,action,reason;
-- Read-only HTTP409 in exact incident window 21h KZ.
WITH windows(w,lo,hi) AS (VALUES ('w2',timestamp '2026-12-30 16:00:00',timestamp '2026-12-30 16:30:00'),('w3',timestamp '2026-12-30 16:30:00',timestamp '2026-12-30 17:00:00')),
routes(action,component) AS (VALUES ('POST /api/orders','trips'),
('GET /api/orders/my','trips'),
('GET /api/orders/active','trips'),
('GET /api/orders/:id','trips'),
('POST /api/orders/:id/offers','trips'),
('POST /api/orders/offers/:offerId/accept','trip_status'),
('POST /api/orders/:id/cancel','trip_status'),
('POST /api/orders/:id/status','trip_status'),
('PATCH /api/orders/:id/status','trip_status'),
('POST /api/intercity/requests','trips'),
('GET /api/intercity/requests/open','trips'),
('GET /api/intercity/requests/my','trips'),
('GET /api/intercity/requests/:id','trips'),
('POST /api/intercity/requests/:id/offers','trips'),
('POST /api/intercity/requests/:id/accept-passenger-price','trip_status'),
('POST /api/intercity/offers/:offerId/accept','trip_status'),
('POST /api/intercity/requests/:id/status','trip_status'),
('POST /api/intercity/requests/:id/cancel','trip_status'),
('GET /api/driver/intercity/active','trips'),
('GET /api/driver/orders/nearby','trips'),
('GET /api/driver/orders/active','trips'),
('GET /api/driver/orders/auction','trips'),
('GET /api/driver/intercity/matching','trips'),
('POST /api/driver/orders/:id/accept','trip_status'),
('POST /api/driver/orders/:id/reject','trip_status')),
failures AS (
SELECT w.w,e.at,e.action,e."userId" AS actor,e."objectId" AS obj,r.component,
CASE WHEN e.message='У вас уже есть активный заказ. Завершите или отмените его перед созданием нового.' THEN 'active_order_exists'
WHEN e.message='На этот маршрут и дату уже есть заявка. Выберите другую дату или откройте существующую заявку.' THEN 'duplicate_intercity_departure'
WHEN e.message IS NULL THEN 'missing_reason'
ELSE 'unclassified' END reason
FROM windows w JOIN public."TechEvent" e ON e.at>=w.lo AND e.at<w.hi
JOIN routes r ON r.action=e.action WHERE e.stage='FINISH' AND e.status=409
),
lineage AS (
SELECT f.*,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND p."userId"=f.actor AND p.action=f.action AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299 AND p.at<f.at AND p.at>=f.at-interval '30 minutes') prior_success,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND p."userId"=f.actor AND p.action=f.action AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299 AND p.at>f.at AND p.at<=f.at+interval '30 minutes') later_success,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND f.obj IS NOT NULL AND p."userId"=f.actor AND p."objectId"=f.obj AND p.action=f.action AND p.stage='FINISH' AND p.status BETWEEN 200 AND 299 AND p.at>f.at AND p.at<=f.at+interval '30 minutes') later_same_obj,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND p."userId"=f.actor AND p.action='GET /api/orders/:id' AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR p.status=304) AND p.at>f.at AND p.at<=f.at+interval '5 minutes') later_city_detail,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND p."userId"=f.actor AND p.action='GET /api/intercity/requests/:id' AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR p.status=304) AND p.at>f.at AND p.at<=f.at+interval '5 minutes') later_intercity_detail
FROM failures f)
SELECT 'C',w,component,action,reason,count(*),count(*) FILTER(WHERE actor IS NOT NULL),
count(*) FILTER(WHERE actor IS NOT NULL AND obj IS NOT NULL),count(*) FILTER(WHERE prior_success),
count(*) FILTER(WHERE later_success),count(*) FILTER(WHERE later_same_obj),
count(*) FILTER(WHERE later_city_detail),count(*) FILTER(WHERE later_intercity_detail)
FROM lineage GROUP BY w,component,action,reason ORDER BY w,component,action,reason;


-- Read-only 404 classification.
WITH windows(w,lo,hi) AS (VALUES ('w2',timestamp '2026-12-30 16:00:00',timestamp '2026-12-30 16:30:00'),('w3',timestamp '2026-12-30 16:30:00',timestamp '2026-12-30 17:00:00')),
routes(action,component) AS (VALUES ('POST /api/orders','trips'),
('GET /api/orders/my','trips'),
('GET /api/orders/active','trips'),
('GET /api/orders/:id','trips'),
('POST /api/orders/:id/offers','trips'),
('POST /api/orders/offers/:offerId/accept','trip_status'),
('POST /api/orders/:id/cancel','trip_status'),
('POST /api/orders/:id/status','trip_status'),
('PATCH /api/orders/:id/status','trip_status'),
('POST /api/intercity/requests','trips'),
('GET /api/intercity/requests/open','trips'),
('GET /api/intercity/requests/my','trips'),
('GET /api/intercity/requests/:id','trips'),
('POST /api/intercity/requests/:id/offers','trips'),
('POST /api/intercity/requests/:id/accept-passenger-price','trip_status'),
('POST /api/intercity/offers/:offerId/accept','trip_status'),
('POST /api/intercity/requests/:id/status','trip_status'),
('POST /api/intercity/requests/:id/cancel','trip_status'),
('GET /api/driver/intercity/active','trips'),
('GET /api/driver/orders/nearby','trips'),
('GET /api/driver/orders/active','trips'),
('GET /api/driver/orders/auction','trips'),
('GET /api/driver/intercity/matching','trips'),
('POST /api/driver/orders/:id/accept','trip_status'),
('POST /api/driver/orders/:id/reject','trip_status')),
failures AS (
SELECT w.w,e.at,e.action,e."userId" AS actor,e."objectId" AS obj,r.component,
CASE WHEN e.message IN ('Order not found','Заказ не найден','Поездка не найдена') THEN 'order_missing'
WHEN e.message IN ('Request not found','Заявка не найдена') THEN 'request_missing'
WHEN e.message='Request not found or not open' THEN 'request_missing_or_closed'
WHEN e.message IN ('Offer not found','Предложение не найдено') THEN 'offer_missing'
WHEN e.message IN ('Driver profile not found','Профиль водителя не найден','Анкета водителя не найдена','Анкета водителя ещё не создана') THEN 'driver_profile_missing'
WHEN e.message IN ('Route application not found','Маршрут не найден') THEN 'route_missing'
WHEN e.message='Аккаунт удалён' THEN 'account_removed'
WHEN e.message IN ('Ссылка на поездку недействительна','Срок действия ссылки истёк') THEN 'link_unavailable'
WHEN e.message IS NULL THEN 'missing_reason'
ELSE 'unclassified' END reason
FROM windows w JOIN public."TechEvent" e ON e.at>=w.lo AND e.at<w.hi
JOIN routes r ON r.action=e.action WHERE e.stage='FINISH' AND e.status=404
),
lineage AS (
SELECT f.*,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND p."userId"=f.actor AND p.action=f.action AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR (f.action LIKE 'GET %' AND p.status=304)) AND p.at<f.at AND p.at>=f.at-interval '30 minutes') prior_success,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND p."userId"=f.actor AND p.action=f.action AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR (f.action LIKE 'GET %' AND p.status=304)) AND p.at>f.at AND p.at<=f.at+interval '30 minutes') later_success,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND f.obj IS NOT NULL AND p."userId"=f.actor AND p."objectId"=f.obj AND p.action=f.action AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR (f.action LIKE 'GET %' AND p.status=304)) AND p.at>f.at AND p.at<=f.at+interval '30 minutes') later_same_obj,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND p."userId"=f.actor AND p.action='GET /api/orders/:id' AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR p.status=304) AND p.at>f.at AND p.at<=f.at+interval '5 minutes') later_city_detail,
EXISTS(SELECT 1 FROM public."TechEvent" p WHERE f.actor IS NOT NULL AND p."userId"=f.actor AND p.action='GET /api/intercity/requests/:id' AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR p.status=304) AND p.at>f.at AND p.at<=f.at+interval '5 minutes') later_intercity_detail
FROM failures f)
SELECT 'D',w,component,action,reason,count(*),count(*) FILTER(WHERE actor IS NOT NULL),
count(*) FILTER(WHERE actor IS NOT NULL AND obj IS NOT NULL),count(*) FILTER(WHERE prior_success),
count(*) FILTER(WHERE later_success),count(*) FILTER(WHERE later_same_obj),
count(*) FILTER(WHERE later_city_detail),count(*) FILTER(WHERE later_intercity_detail)
FROM lineage GROUP BY w,component,action,reason ORDER BY w,component,action,reason;

-- Exact 404 city-detail cohort only: compare existence, never return data or IDs.
WITH failures AS (
 SELECT e.at,e."objectId" obj,e."userId" actor
 FROM public."TechEvent" e
 WHERE e.at>=timestamp '2026-12-30 16:30:00' AND e.at<timestamp '2026-12-30 17:00:00'
   AND e.action='GET /api/orders/:id' AND e.stage='FINISH' AND e.status=404
   AND e.message IN ('Order not found','Заказ не найден','Поездка не найдена')
),
checks AS (
 SELECT f.*,
  EXISTS(SELECT 1 FROM public."Order" o WHERE o.id=f.obj) city_exists,
  EXISTS(SELECT 1 FROM public."IntercityRequest" r WHERE r.id=f.obj) intercity_exists,
  EXISTS(SELECT 1 FROM public."TechEvent" p WHERE p."objectId"=f.obj AND p."userId"=f.actor AND p.action='GET /api/orders/:id' AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR p.status=304) AND p.at>=f.at-interval '24 hours' AND p.at<f.at) prior_city,
  EXISTS(SELECT 1 FROM public."TechEvent" p WHERE p."objectId"=f.obj AND p."userId"=f.actor AND p.action='GET /api/intercity/requests/:id' AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR p.status=304) AND p.at>=f.at-interval '24 hours' AND p.at<f.at) prior_intercity,
  EXISTS(SELECT 1 FROM public."TechEvent" p WHERE p."objectId"=f.obj AND p."userId"=f.actor AND p.action='GET /api/intercity/requests/:id' AND p.stage='FINISH' AND (p.status BETWEEN 200 AND 299 OR p.status=304) AND p.at>f.at AND p.at<=f.at+interval '30 minutes') later_intercity
 FROM failures f
)
SELECT 'X','w3',count(*),count(DISTINCT obj),count(DISTINCT actor),count(*) FILTER (WHERE city_exists),
 count(*) FILTER (WHERE intercity_exists),count(*) FILTER (WHERE NOT city_exists AND NOT intercity_exists),
 count(*) FILTER (WHERE prior_city),count(*) FILTER (WHERE prior_intercity),count(*) FILTER (WHERE later_intercity)
FROM checks HAVING count(*)>0;
COMMIT;
