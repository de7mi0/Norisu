# Store listing text — Saloni (صالوني)

Paste-ready text for App Store Connect and Google Play Console, in English and
Arabic. Every length below was counted by `scripts/check-store-text.mjs`, which
fails if a field is over its limit — re-run it after editing anything here.

**Rule for this file: only what the app does today.** It says nothing about
notifications, because inside the native apps push is not built yet; add the
marked lines back when it is. It never says "pay in the app": customers pay the
salon at their visit.

Links (change to your own domain once you have one):

| | |
|---|---|
| Privacy policy | https://de7mi0.github.io/Norisu/?legal |
| Account deletion (Google asks for this) | https://de7mi0.github.io/Norisu/?legal=delete |
| Support / contact | muh.business@gmail.com |
| Marketing / website | https://de7mi0.github.io/Norisu/ |

---

## Apple App Store

Primary category: **Lifestyle**. (Apple has no Beauty category.)

### English (U.S.) — or English (U.K.)

<!-- field: apple.name.en max=30 -->
**Name**
```
Saloni – Salon Booking
```

<!-- field: apple.subtitle.en max=30 -->
**Subtitle**
```
Book salons across Saudi
```

<!-- field: apple.promo.en max=170 -->
**Promotional text**
```
Find a salon, pick your services and specialist, and book a time that is really free — in English or Arabic. You pay the salon at your visit; Saloni adds no fees.
```

<!-- field: apple.keywords.en max=100 -->
**Keywords** (comma-separated, no spaces after commas)
```
salon,booking,hair,beauty,barber,nails,spa,appointment,riyadh,jeddah,makeup,bridal,facial
```

<!-- field: apple.description.en max=4000 -->
**Description**
```
Saloni is the easy way to book a salon in Saudi Arabia — and, for salon owners, a simple way to run the day.

FOR CUSTOMERS
• Find a salon by name and city, in English or Arabic
• See each salon's services, prices, opening hours, team and reviews
• Pick one or several services and a specialist — or whoever is free
• Choose from times that are really available, worked out from the salon's own hours and bookings
• Confirm in seconds. You pay the salon at your visit, and Saloni adds no fees
• Reschedule or cancel from your bookings, and leave a review after your visit
• Join a waitlist when a day is full, and claim a freed seat in the app
• Message a salon directly, or ask the Saloni team for help
• Save your favourite salons and share them with friends

FOR SALON OWNERS
• Register your salon; it appears to customers once we have checked your commercial registration
• Your day at a glance: today's bookings, value booked, occupancy and rating
• A calendar to confirm, start, complete or reassign each appointment
• Add walk-ins and phone bookings so your chairs are never double-booked
• Block out time for a stylist or the whole salon
• Manage services, prices, team, opening hours and photos
• Reply to reviews and answer customers' messages
• See your waitlist, and what you owe Saloni each month

BUILT FOR SAUDI ARABIA
Fully bilingual, with a true right-to-left Arabic layout. Sign in with a one-time code — there is no password to remember. Delete your account at any time from your profile.

Saloni is operated by Oilgy Establishment, Jeddah.
```

### Arabic (العربية)

<!-- field: apple.name.ar max=30 -->
**الاسم**
```
صالوني – حجز الصالونات
```

<!-- field: apple.subtitle.ar max=30 -->
**العنوان الفرعي**
```
احجز صالونك في السعودية
```

<!-- field: apple.promo.ar max=170 -->
**النص الترويجي**
```
اعثر على صالون، واختر خدماتك والمختص، واحجز وقتاً متاحاً فعلاً — بالعربية أو الإنجليزية. تدفع للصالون عند زيارتك، وصالوني لا يضيف أي رسوم.
```

<!-- field: apple.keywords.ar max=100 -->
**الكلمات المفتاحية**
```
صالون,حجز,تجميل,شعر,حلاق,أظافر,سبا,موعد,الرياض,جدة,مكياج,عرائس,بشرة,حلاقة,نسائي
```

<!-- field: apple.description.ar max=4000 -->
**الوصف**
```
صالوني هو الطريقة الأسهل لحجز صالون في المملكة العربية السعودية — وطريقة بسيطة لأصحاب الصالونات لإدارة يومهم.

للعملاء
• ابحث عن صالون بالاسم والمدينة، بالعربية أو الإنجليزية
• اطّلع على خدمات كل صالون وأسعاره ومواعيد عمله وفريقه وتقييماته
• اختر خدمة أو أكثر ومختصاً بعينه — أو أي مختص متاح
• اختر من أوقات متاحة فعلاً، محسوبة من مواعيد الصالون وحجوزاته
• أكّد حجزك في ثوانٍ. تدفع للصالون عند زيارتك، وصالوني لا يضيف أي رسوم
• غيّر موعدك أو ألغه من حجوزاتك، وقيّم زيارتك بعدها
• انضم إلى قائمة الانتظار عندما يكتمل اليوم، واحجز المقعد الذي يتاح من التطبيق
• راسل الصالون مباشرة، أو اطلب المساعدة من فريق صالوني
• احفظ صالوناتك المفضلة وشاركها مع صديقاتك وأصدقائك

لأصحاب الصالونات
• سجّل صالونك؛ يظهر للعملاء بعد أن نتحقق من سجلك التجاري
• يومك في لمحة: حجوزات اليوم وقيمتها ونسبة الإشغال والتقييم
• تقويم لتأكيد كل موعد أو بدئه أو إكماله أو نقله لمختص آخر
• أضف الحجوزات المباشرة والهاتفية فلا يُحجز الكرسي مرتين
• احجب وقتاً لمختص أو للصالون كله
• أدر خدماتك وأسعارك وفريقك ومواعيد العمل والصور
• ردّ على التقييمات ورسائل العملاء
• تابع قائمة الانتظار، وما عليك لصالوني كل شهر

مصمّم للسعودية
ثنائي اللغة بالكامل، بتصميم عربي حقيقي من اليمين إلى اليسار. سجّل الدخول برمز لمرة واحدة — لا كلمة مرور تحفظها. احذف حسابك في أي وقت من صفحة حسابك.

تشغّل صالوني مؤسسة أويلجي، جدة.
```

---

## Google Play

Category: **Beauty**. Contact e-mail: muh.business@gmail.com.

### English (en-US)

<!-- field: google.name.en max=30 -->
**App name**
```
Saloni – Salon Booking
```

<!-- field: google.short.en max=80 -->
**Short description**
```
Book salons in Saudi Arabia in English or Arabic. Pay the salon at your visit.
```

**Full description:** the same text as the App Store description above.

### Arabic (ar)

<!-- field: google.name.ar max=30 -->
**اسم التطبيق**
```
صالوني – حجز الصالونات
```

<!-- field: google.short.ar max=80 -->
**الوصف المختصر**
```
احجز صالونك في السعودية بالعربية أو الإنجليزية، وادفع للصالون عند زيارتك.
```

**الوصف الكامل:** نفس وصف App Store العربي أعلاه.

---

## Add these lines back once native notifications ship

- EN, customers: `• Get a notification the moment a waitlisted seat opens up`
- AR, customers: `• يصلك إشعار فور توفّر مقعد في قائمة الانتظار`
