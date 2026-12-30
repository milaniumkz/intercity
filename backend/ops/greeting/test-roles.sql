-- Disposable PostgreSQL fixture. No credentials, no membership, no shared admin role.
CREATE ROLE ny_fixture LOGIN NOSUPERUSER NOINHERIT NOCREATEDB NOCREATEROLE;
CREATE ROLE ny_worker LOGIN NOSUPERUSER NOINHERIT NOCREATEDB NOCREATEROLE;
CREATE ROLE ny2027_inspect LOGIN NOSUPERUSER NOINHERIT NOCREATEDB NOCREATEROLE;
GRANT CONNECT ON DATABASE ny2027_operator TO ny_fixture,ny_worker,ny2027_inspect;
GRANT USAGE ON SCHEMA public TO ny_fixture,ny_worker,ny2027_inspect;
GRANT SELECT(id,role,phone,"blockedAt","cityId","pushToken") ON "User" TO ny_fixture,ny_worker,ny2027_inspect;
GRANT SELECT(id,"countryCode",name,lat,lng) ON "City" TO ny_fixture,ny_worker,ny2027_inspect;
GRANT SELECT(id,"userId") ON "DriverProfile" TO ny_fixture,ny_worker,ny2027_inspect;
GRANT SELECT("driverId") ON "DriverOnline" TO ny_fixture,ny_worker,ny2027_inspect;
GRANT SELECT ON "NotificationDispatchJob" TO ny_fixture;
GRANT SELECT,INSERT ON "NotificationCampaign","GreetingAuthorization","GreetingWindow" TO ny_fixture;
GRANT SELECT,INSERT ON "GreetingOperatorLog" TO ny_fixture,ny_worker;
GRANT SELECT ON "NotificationDispatchJob","NotificationCampaign","GreetingWindow","GreetingAttempt","GreetingOperatorLog" TO ny2027_inspect;
GRANT SELECT ON "NotificationCampaign","GreetingAuthorization","GreetingWindow" TO ny_worker;
GRANT SELECT,INSERT ON "GreetingAttempt" TO ny_worker;
GRANT UPDATE ("isSent","sentAt","updatedAt") ON "NotificationCampaign" TO ny_worker;
GRANT UPDATE ("closedAt") ON "GreetingWindow" TO ny_worker;
GRANT UPDATE ("state","finishedAt") ON "GreetingAttempt" TO ny_worker;
