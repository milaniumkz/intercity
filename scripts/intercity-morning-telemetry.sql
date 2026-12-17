BEGIN READ ONLY;
SET LOCAL statement_timeout = '15s';
SET LOCAL TIME ZONE 'UTC';

WITH routes(method_path, component) AS (
    VALUES
        ('POST /api/orders', 'trips'),
        ('GET /api/orders/my', 'trips'),
        ('GET /api/orders/active', 'trips'),
        ('GET /api/orders/:id', 'trips'),
        ('POST /api/orders/:id/offers', 'trips'),
        ('POST /api/orders/offers/:offerId/accept', 'trip_status'),
        ('POST /api/orders/:id/cancel', 'trip_status'),
        ('POST /api/orders/:id/status', 'trip_status'),
        ('PATCH /api/orders/:id/status', 'trip_status'),
        ('POST /api/intercity/requests', 'trips'),
        ('GET /api/intercity/requests/open', 'trips'),
        ('GET /api/intercity/requests/my', 'trips'),
        ('GET /api/intercity/requests/:id', 'trips'),
        ('POST /api/intercity/requests/:id/offers', 'trips'),
        ('POST /api/intercity/requests/:id/accept-passenger-price', 'trip_status'),
        ('POST /api/intercity/offers/:offerId/accept', 'trip_status'),
        ('POST /api/intercity/requests/:id/status', 'trip_status'),
        ('POST /api/intercity/requests/:id/cancel', 'trip_status'),
        ('GET /api/driver/intercity/active', 'trips'),
        ('GET /api/driver/orders/nearby', 'trips'),
        ('GET /api/driver/orders/active', 'trips'),
        ('GET /api/driver/orders/auction', 'trips'),
        ('GET /api/driver/intercity/matching', 'trips'),
        ('POST /api/driver/orders/:id/accept', 'trip_status'),
        ('POST /api/driver/orders/:id/reject', 'trip_status'),
        ('POST /api/auth/push-token', 'notifications'),
        ('POST /api/admin/attention/push-subscribe', 'notifications'),
        ('POST /api/admin/attention/native-push', 'notifications'),
        ('POST /api/technical/native-push', 'notifications'),
        ('POST /api/technical/push', 'notifications'),
        ('GET /api/technical/notifications', 'notifications'),
        ('GET /api/auth/referral', 'referrals'),
        ('GET /api/auth/referral-validity', 'referrals')
)
SELECT to_char(date_trunc('hour', event.at), 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
       event.status, routes.component, count(*)
FROM routes
JOIN public."TechEvent" AS event ON event.action = routes.method_path
WHERE event.at >= (CURRENT_TIMESTAMP AT TIME ZONE 'UTC') - interval '24 hours'
  AND event.at <= (CURRENT_TIMESTAMP AT TIME ZONE 'UTC')
  AND event.stage = 'FINISH'
  AND event.status BETWEEN 400 AND 599
GROUP BY date_trunc('hour', event.at), event.status, routes.component
ORDER BY 1, 2, 3;
COMMIT;
