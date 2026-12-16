CREATE TABLE public."TechEvent" (
    at timestamp NOT NULL,
    action text NOT NULL,
    stage text NOT NULL,
    status int,
    message text
);
INSERT INTO public."TechEvent"
SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'UTC') - row.age, row.action, row.stage,
       row.status, 'SECRET_FIXTURE +77001234567 name@example.com'
FROM (VALUES
    (interval '1 hour', 'POST /api/orders', 'FINISH', 500),
    (interval '1 hour', 'POST /api/orders', 'FINISH', 500),
    (interval '1 hour', 'PATCH /api/orders/:id/status', 'FINISH', 409),
    (interval '1 hour', 'POST /api/auth/push-token', 'FINISH', 503),
    (interval '1 hour', 'GET /api/auth/referral-validity', 'FINISH', 404),
    (interval '25 hours', 'POST /api/orders', 'FINISH', 501),
    (interval '1 hour', 'POST /api/orders', 'START', 501),
    (interval '1 hour', 'POST /api/payments/SECRET_FIXTURE', 'FINISH', 501),
    (interval '1 hour', 'POST /api/orders/SECRET_FIXTURE', 'FINISH', 501),
    (interval '1 hour', 'GET /api/auth/referral-validity?code=SECRET_FIXTURE', 'FINISH', 501),
    (interval '1 hour', 'POST /api/orders', 'FINISH', 201)
) AS row(age, action, stage, status);
