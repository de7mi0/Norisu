-- 0032: what a phone's push registration may look like.
--
-- The Android and iPhone apps register a Firebase Cloud Messaging token in
-- push_subscriptions.endpoint, through the same register_push_device() the
-- browser uses (src/lib/nativePush.ts). 0029 held a *web* endpoint to the push
-- services' own hosts, because the worker POSTs to it; a native token is never
-- fetched — the worker sends it to Firebase inside a JSON body — but it was
-- held to nothing at all, so an account could store any text of any length
-- there and the worker would carry it to Google.
--
-- An FCM registration token is letters, digits, '_', '-' and ':' — about 160
-- characters today. Twenty to five hundred leaves room for Google to lengthen
-- it without letting a URL, a script or a megabyte through. A check constraint
-- rather than a test in the function, for 0029's reason: a rule in one place is
-- a rule until somebody finds the other place.

-- Length and characters checked separately: a Postgres regex cannot count past
-- 255, so {20,500} is not a pattern it accepts.
delete from push_subscriptions
 where platform in ('android', 'ios')
   and not (length(endpoint) between 20 and 500 and endpoint ~ '^[A-Za-z0-9_:-]+$');

alter table push_subscriptions
  add constraint push_native_token_shape
  check (platform not in ('android', 'ios')
         or (length(endpoint) between 20 and 500 and endpoint ~ '^[A-Za-z0-9_:-]+$'));
