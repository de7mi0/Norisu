import {
  useCallback,
  useEffect,
  useMemo,
  useReducer,
  useRef,
  useState,
  type ReactNode,
} from 'react';
import { appReducer, initialStateFor } from './appReducer';
import { AppContext, dateAtOffset, type AppContextValue, type CatalogSource } from './context';
import { REPLY_DELAY } from './replies';
import { loadSaved, setSaved } from '../data/saved';
import { remindersEnabled } from '../data/notices';
import {
  answerFor,
  answerForTopic,
  TOPICS,
  type AssistantAction,
  type AssistantMessage,
  type TopicKey,
} from './assistant';
import {
  loadInbox,
  loadThread,
  postMessage,
  startConversation,
  type Inbox,
  type MessageFailure,
  type Thread,
} from '../data/conversations';
import { useSession } from './useSession';
import { useLiveRefresh } from '../hooks/useLiveRefresh';
import { demoCatalog, loadCatalog, type Catalog } from '../data/repository';
import {
  cancelBooking as cancelBookingRow,
  createBooking,
  loadMyBookings,
  rescheduleBooking as moveBooking,
  splitByTime,
  type BookingFailure,
} from '../data/bookings';
import {
  addService,
  addStaff,
  archiveService,
  archiveStaff,
  closeSalon as closeSalonRow,
  createSalon,
  loadMySalon,
  saveProfile,
  setServiceActive,
  updateService,
  updateStaff,
  saveDayHours,
  saveSlotStep,
  saveWaitlistEnabled,
  type DayHours,
  type OwnerState,
  type CatalogFailure,
  type CloseSalonFailure,
  type OwnerWriteFailure,
  type RegisterFailure,
  type SalonDraft,
  type ServiceDraft,
  type StaffDraft,
  landsOnDashboard,
} from '../data/owner';
import { INITIAL_BOOKINGS, PAST_BOOKINGS } from '../data/reviews';
import {
  claimOffer,
  claimOfferByToken,
  extendOffer,
  joinWaitlist as joinWaitlistRow,
  leaveWaitlist as leaveWaitlistRow,
  loadMyWaitlist,
  loadSalonWaitlist,
  reofferSlot,
  type MyWaitlist,
  type SalonWaitlist,
  type WaitlistFailure,
  type WaitlistRequest,
} from '../data/waitlist';
import { isPushConfigured, pushState, registerWorker, subscribe as subscribeToPush, syncExisting } from '../lib/push';
import { startNativePush } from '../lib/nativePush';
import {
  deletePhoto as deletePhotoRow,
  describePhoto as describePhotoRow,
  loadPhotos,
  makeCover as makeCoverRow,
  uploadPhoto as uploadPhotoRow,
  type PhotoFailure,
  type SalonPhoto,
} from '../data/photos';
import {
  blockTime as blockTimeRow,
  loadTimeOff,
  unblockTime as unblockTimeRow,
  type TimeBlock,
  type TimeOffFailure,
} from '../data/timeOff';
import {
  loadSalonReviews,
  loadVendorDay,
  reassignAppointment,
  replyToReview,
  setAppointmentStatus,
  type AppointmentFailure,
  type AppointmentStatus,
  type VendorDay,
  type VendorReviews,
  createWalkIn,
  type WalkInDraft,
  type WalkInFailure,
} from '../data/vendorBookings';
import { loadCommission, type CommissionState } from '../data/commission';
import {
  closeSalonAsAdmin,
  loadAdminSalons,
  publishSalon,
  rejectSalon,
  setCommission as setSalonCommission,
  verifySalon,
  type AdminFailure,
  type AdminState,
} from '../data/admin';
import {
  demoAvailability,
  loadAvailability,
  totalMinutes,
  type Availability,
} from '../data/availability';
import { VAT_RATE, priceNow, withVat } from '../data/services';
import { ANY_PROFESSIONAL } from '../data/staff';
import { CITIES } from '../data/cities';
import {
  loadPublicReviews,
  writeReview,
  type PublicReviews,
  type ReviewFailure,
} from '../data/customerReviews';
import { LOAD_TIMEOUT_MS, isSupabaseConfigured } from '../lib/supabase';
import type { CropRect } from '../lib/images';
import {
  CODE_LENGTH,
  deleteAccount as deleteAccountRow,
  normalizeIdentifier,
  sendPasscode,
  verifyPasscode,
  type DeleteAccountFailure,
} from '../lib/auth';
import { dayLabel, dictionaryFor, formatMoney } from '../i18n';
import type { Booking, CustomerScreen, Lang } from '../types';

const CITY_STORAGE_KEY = 'saloni.city';
const MODE_STORAGE_KEY = 'saloni.mode';

/** The side of the app this device last used while signed in, if any. */
function storedMode(): 'customer' | 'vendor' | 'admin' | null {
  try {
    const value = window.localStorage.getItem(MODE_STORAGE_KEY);
    return value === 'customer' || value === 'vendor' || value === 'admin' ? value : null;
  } catch {
    return null;
  }
}

/** The city chosen on an earlier visit, if it is still one the app lists. */
function storedCity(): string | null {
  try {
    const value = window.localStorage.getItem(CITY_STORAGE_KEY);
    return value && CITIES.some((city) => city.id === value) ? value : null;
  } catch {
    return null;
  }
}

export function AppProvider({ children }: { children: ReactNode }) {
  // `?legal` is resolved into the very first state rather than dispatched from
  // an effect, so a store reviewer following a policy link lands on the policy
  // instead of watching the chooser flash past on the way to it. Unlike
  // `?claim` below, the parameter is deliberately *left in the address bar*:
  // re-reading a policy is idempotent, and a reviewer who reloads or shares
  // the link should get the same page back.
  const [state, dispatch] = useReducer(appReducer, window.location.search, (search: string) => ({
    ...initialStateFor(search),
    city: storedCity(),
  }));

  // The chosen city is a per-device convenience, so browser storage is the
  // right home for it — and it is read and written defensively, because
  // storage can be missing or refused (private windows, blocked site data) and
  // the app must work exactly the same without it.
  useEffect(() => {
    try {
      if (state.city) window.localStorage.setItem(CITY_STORAGE_KEY, state.city);
      else window.localStorage.removeItem(CITY_STORAGE_KEY);
    } catch {
      // Not remembered this time; nothing else depends on it.
    }
  }, [state.city]);

  // The catalogue starts as the bundled sample data so the app renders
  // immediately, then swaps to live rows once they arrive.
  const [catalog, setCatalog] = useState<Catalog>(() => demoCatalog());
  const [catalogSource, setCatalogSource] = useState<CatalogSource>(
    isSupabaseConfigured ? 'loading' : 'demo',
  );
  const [catalogError, setCatalogError] = useState<string | null>(null);

  // A quiet re-read for later: the ratings, prices, photographs and salons
  // that changed since the app opened. A failure keeps what is shown.
  const reloadCatalog = useCallback(async () => {
    if (!isSupabaseConfigured) return;
    try {
      const loaded = await loadCatalog();
      if (loaded.salons.length === 0) return;
      setCatalog(loaded);
      setCatalogSource('live');
    } catch {
      // Still the last good copy; the next re-read may succeed.
    }
  }, []);

  useEffect(() => {
    if (!isSupabaseConfigured) return;
    let cancelled = false;

    loadCatalog()
      .then((loaded) => {
        if (cancelled) return;
        // An empty database means the seed has not been run; keep the demo
        // data rather than showing an empty app.
        if (loaded.salons.length === 0) {
          setCatalogSource('demo');
          return;
        }
        setCatalog(loaded);
        setCatalogSource('live');
      })
      .catch((error: unknown) => {
        if (cancelled) return;
        setCatalogError(error instanceof Error ? error.message : String(error));
        setCatalogSource('error');
      });

    return () => {
      cancelled = true;
    };
  }, []);

  // Every simulated delay is tracked so it can be cancelled on unmount.
  const timers = useRef<Set<ReturnType<typeof setTimeout>>>(new Set());
  const toastTimer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const later = useCallback((fn: () => void, delay: number) => {
    const id = setTimeout(() => {
      timers.current.delete(id);
      fn();
    }, delay);
    timers.current.add(id);
    return id;
  }, []);

  useEffect(() => {
    const pending = timers.current;
    return () => {
      pending.forEach(clearTimeout);
      pending.clear();
      if (toastTimer.current) clearTimeout(toastTimer.current);
    };
  }, []);

  const isArabic = state.lang === 'ar';
  const t = useMemo(() => dictionaryFor(state.lang), [state.lang]);
  const money = useCallback(
    (amount: number) => formatMoney(amount, state.lang),
    [state.lang],
  );

  const salon = useMemo(
    () => catalog.salons.find((item) => item.id === state.salonId) ?? catalog.salons[0],
    [catalog.salons, state.salonId],
  );

  const salonServices = useMemo(
    () => catalog.servicesBySalon[salon?.id] ?? [],
    [catalog.servicesBySalon, salon],
  );

  const salonStaff = useMemo(
    () => catalog.staffBySalon[salon?.id] ?? [],
    [catalog.staffBySalon, salon],
  );

  // The salon being viewed, not the salon being run: `photos` further down is
  // the owner's own, loaded separately because an unpublished salon is not in
  // the catalogue at all.
  const salonPhotos = useMemo(
    () => catalog.photosBySalon[salon?.id] ?? [],
    [catalog.photosBySalon, salon],
  );

  const selectedServices = useMemo(
    () => salonServices.filter((service) => state.selected[service.id]),
    [salonServices, state.selected],
  );

  const totals = useMemo(() => {
    const subtotal = selectedServices.reduce((sum, service) => sum + service.price, 0);
    const total = selectedServices.reduce((sum, service) => sum + priceNow(service), 0);
    // To the halala, as create_booking() computes it: VAT used to be rounded
    // to whole riyals here, so SAR 150 showed as 173 and was booked at 172.50.
    const vat = Math.round(total * VAT_RATE * 100) / 100;
    const grandTotal = Math.round((total + vat) * 100) / 100;
    // The two figures checkout lists, VAT included like every other price.
    const subtotalInclVat = withVat(subtotal);
    const savingsInclVat = Math.round((subtotalInclVat - grandTotal) * 100) / 100;
    return { subtotal, total, savings: subtotal - total, vat, grandTotal, subtotalInclVat, savingsInclVat };
  }, [selectedServices]);

  const staffMember = useMemo(
    () => salonStaff.find((person) => person.id === state.staffId),
    [salonStaff, state.staffId],
  );

  const staffName = staffMember
    ? isArabic
      ? staffMember.arName
      : staffMember.name
    : isArabic
      ? ANY_PROFESSIONAL.ar
      : ANY_PROFESSIONAL.en;

  const dateSummary = useMemo(
    () => dayLabel(dateAtOffset(state.dateIdx), state.lang),
    [state.dateIdx, state.lang],
  );

  const slotSummary = state.slotTime ?? '—';

  const flash = useCallback((message: string) => {
    dispatch({ type: 'setToast', message });
    if (toastTimer.current) clearTimeout(toastTimer.current);
    toastTimer.current = setTimeout(
      () => dispatch({ type: 'setToast', message: '' }),
      REPLY_DELAY.toast,
    );
  }, []);

  const session = useSession();
  const { profile, setProfileLocale, signOut: endSession } = session;

  // Bookings are remote state, like the catalogue and the session, so they live
  // here rather than in the reducer. Without a backend or a signed-in customer
  // there is nowhere to persist them, and the app falls back to the browser-only
  // behaviour it had before — still usable, still honest about it.
  const persistBookings = isSupabaseConfigured && session.status === 'signedIn';
  const [savedBookings, setSavedBookings] = useState<Booking[]>([]);
  const [localBookings, setLocalBookings] = useState<Booking[]>(INITIAL_BOOKINGS);
  const [bookingsLoading, setBookingsLoading] = useState(false);
  const [lastReference, setLastReference] = useState('');

  const userId = session.user?.id ?? '';

  const refreshBookings = useCallback(async () => {
    if (!isSupabaseConfigured || !userId) return;
    setBookingsLoading(true);
    const rows = await loadMyBookings();
    if (rows) setSavedBookings(rows);
    setBookingsLoading(false);
  }, [userId]);

  useEffect(() => {
    if (!userId) {
      setSavedBookings([]);
      return;
    }
    void refreshBookings();
  }, [refreshBookings, userId]);

  // ---------------------------------------------------------------------
  // Arriving from a notification
  // ---------------------------------------------------------------------

  // ?salon=<id>, from a shared link: open that salon once the catalogue that
  // contains it has arrived. Read once and stripped, like ?claim.
  const sharedSalon = useRef<string | null>(null);
  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const id = params.get('salon');
    if (!id || !/^[0-9a-z-]{1,64}$/i.test(id)) return;
    sharedSalon.current = id;
    params.delete('salon');
    const rest = params.toString();
    window.history.replaceState(
      {},
      '',
      `${window.location.pathname}${rest ? `?${rest}` : ''}${window.location.hash}`,
    );
  }, []);
  useEffect(() => {
    const id = sharedSalon.current;
    if (!id || catalogSource === 'loading') return;
    if (catalog.salons.some((salon) => salon.id === id)) {
      sharedSalon.current = null;
      dispatch({ type: 'pickMode', mode: 'customer' });
      dispatch({ type: 'openSalon', salonId: id });
    } else if (catalogSource !== 'demo' || !isSupabaseConfigured) {
      sharedSalon.current = null;
    }
  }, [catalog.salons, catalogSource]);

  // The token from ?claim=, held until there is an account to claim it for.
  const pendingClaim = useRef<string | null>(null);
  const claimPrompted = useRef(false);

  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const token = params.get('claim');
    if (!token || !/^[0-9a-f-]{36}$/i.test(token)) return;

    pendingClaim.current = token;

    // Strip it immediately. Otherwise a refresh — or the browser restoring the
    // tab tomorrow — tries to claim a seat that was taken, or already theirs,
    // and shows an error about something they did successfully yesterday.
    params.delete('claim');
    const rest = params.toString();
    window.history.replaceState(
      {},
      '',
      `${window.location.pathname}${rest ? `?${rest}` : ''}${window.location.hash}`,
    );
  }, []);

  // The service worker is registered on every load, permission or not: it is
  // also what makes Saloni installable, and installing is the step an iPhone
  // has to take before push is even offered. Registering does not ask for
  // anything and shows nothing.
  useEffect(() => {
    void registerWorker();
    // The phone apps' half (lib/nativePush.ts): what the phone allows, the
    // token kept current, and a tapped notification opened in the app. A no-op
    // in a browser and while native push is switched off.
    void startNativePush();
  }, []);

  // A subscription made before signing in belongs to nobody, and push services
  // rotate endpoints on their own schedule. Re-registering whenever an account
  // appears is what keeps this browser attached to the right person;
  // register_push_device() is idempotent, so it costs one request.
  useEffect(() => {
    if (!userId) return;
    void syncExisting();
  }, [userId]);

  const { upcomingBookings, pastBookings } = useMemo(() => {
    if (!persistBookings) {
      // No account behind them, so there is no real clock to sort against —
      // the prototype's two fixed sample lists stand in.
      return { upcomingBookings: localBookings, pastBookings: PAST_BOOKINGS };
    }
    const { upcoming, past } = splitByTime(savedBookings);
    return { upcomingBookings: upcoming, pastBookings: past };
  }, [localBookings, persistBookings, savedBookings]);

  // Availability is remote state, like the catalogue and the session, so it
  // lives here rather than in the reducer. The reducer only holds the *choice*
  // the customer made.
  const [availability, setAvailability] = useState<Availability>(() =>
    isSupabaseConfigured ? { slots: [], source: 'loading' } : demoAvailability(),
  );
  // Which stylist the list above was asked about ('any' is null), so a list
  // still on screen from the previous choice is never judged as the new one.
  const [availabilityStaff, setAvailabilityStaff] = useState<string | null>(null);
  // Times the chosen stylist cannot take but somebody else at the salon can.
  const [othersFree, setOthersFree] = useState<ReadonlySet<string>>(() => new Set());

  // Moving an appointment keeps its original length, which no longer matches
  // whatever is in the cart, so the duration comes from the booking itself.
  const rescheduleTarget = useMemo(
    () =>
      state.reschedule && state.rescheduleId
        ? [...upcomingBookings, ...pastBookings].find((booking) => booking.id === state.rescheduleId)
        : undefined,
    [pastBookings, state.reschedule, state.rescheduleId, upcomingBookings],
  );

  const rescheduleMinutes = useMemo(() => {
    const target = rescheduleTarget;
    if (!target?.startsAt || !target.endsAt) return 0;
    return Math.round(
      (new Date(target.endsAt).getTime() - new Date(target.startsAt).getTime()) / 60000,
    );
  }, [rescheduleTarget]);

  const bookingMinutes = state.reschedule
    ? rescheduleMinutes
    : totalMinutes(selectedServices);

  // "any" is a UI affordance, not a staff row; the database reads null as
  // "any professional" and counts the salon's capacity instead.
  //
  // Moving a booking asks about that booking's own specialist, never the one
  // last tapped while browsing. startReschedule leaves state.staffId alone, so
  // using it here sent whichever stylist the customer had most recently picked
  // — often at a different salon. The database, asked when a stylist from
  // salon B is free at salon A, truthfully answered "never", and every time
  // on the screen showed as taken.
  const chosenStaffId = state.reschedule
    ? (rescheduleTarget?.requestedStaffId ?? null)
    : state.staffId && state.staffId !== 'any'
      ? state.staffId
      : null;

  useEffect(() => {
    // Only the time picker needs this, and only live rows can be asked about:
    // the demo catalogue's ids are not real salons.
    if (state.screen !== 'time') return;
    if (!isSupabaseConfigured || catalogSource !== 'live') {
      setAvailability(demoAvailability(state.dateIdx));
      setAvailabilityStaff(chosenStaffId);
      setOthersFree(new Set());
      return;
    }

    let cancelled = false;
    setAvailability({ slots: [], source: 'loading' });
    setAvailabilityStaff(chosenStaffId);
    setOthersFree(new Set());
    const query = {
      salonId: salon.id,
      day: dateAtOffset(state.dateIdx),
      services: state.reschedule ? [] : selectedServices,
      durationMinutes: bookingMinutes,
      excludeBookingId: state.rescheduleId,
    };
    // With a particular stylist chosen, also ask whether ANYBODY is free. A
    // customer who picked Layla and found 16:30 taken was offered only the
    // waiting list, though the salon's other stylist was free all afternoon —
    // reported by the owner trying it. Those times are now offered "with
    // another stylist" instead. Not while moving a booking: that keeps its
    // own specialist.
    if (chosenStaffId !== null && !state.reschedule) {
      void loadAvailability({ ...query, staffId: null }).then((anyone) => {
        if (cancelled || anyone.source !== 'live') return;
        setOthersFree(new Set(anyone.slots.filter((slot) => slot.free).map((slot) => slot.time)));
      });
    }
    void loadAvailability({ ...query, staffId: chosenStaffId }).then((result) => {
      if (cancelled) return;
      // A failed live lookup falls back to sample times — but never to the
      // sample week's scripted full day. That script exists for the offline
      // waitlist demo; applied to a real salon after a slow request, it told a
      // customer the fifth day was fully booked when nobody had asked the
      // salon at all.
      setAvailability(result.source === 'error' ? { ...demoAvailability(), source: 'error' } : result);
    });

    return () => {
      cancelled = true;
    };
  }, [
    bookingMinutes,
    catalogSource,
    chosenStaffId,
    salon.id,
    selectedServices,
    state.dateIdx,
    state.reschedule,
    state.rescheduleId,
    state.screen,
  ]);

  // Take a time the chosen stylist is busy at but somebody else is free:
  // switch to "any professional", which create_booking() turns into whichever
  // stylist is free then. The toast says so, because the stylist the customer
  // picked is not the one they will see.
  const pickSlotWithAnyone = useCallback(
    (time: string) => {
      dispatch({ type: 'pickStaff', staffId: 'any' });
      dispatch({ type: 'pickSlot', time });
      flash(t.otherStylistPicked.replace('{time}', time));
    },
    [flash, t],
  );

  // A time chosen before the list reloaded may no longer be on it — the
  // customer changed staff member, or somebody else took it. Dropping it here
  // stops an unbookable choice being carried into checkout.
  useEffect(() => {
    if (state.slotTime == null || availability.source === 'loading') return;
    // The list on screen still belongs to the stylist chosen before — the
    // one just switched away from to take a time somebody else has free.
    // Judging the new choice against it would drop the time just picked.
    if (availabilityStaff !== chosenStaffId) return;
    const stillFree = availability.slots.some(
      (slot) => slot.time === state.slotTime && slot.free,
    );
    if (!stillFree) dispatch({ type: 'clearSlot' });
  }, [availability, availabilityStaff, chosenStaffId, state.slotTime]);

  // Which salon the signed-in user owns, if any. Remote state, so it lives here
  // rather than in the reducer — same split as the catalogue and the session.
  // Until this resolves the vendor portal shows sample data and says so.
  const [owner, setOwner] = useState<OwnerState>({
    status: isSupabaseConfigured ? 'loading' : 'unavailable',
    salon: null,
  });

  useEffect(() => {
    if (!isSupabaseConfigured) {
      setOwner({ status: 'unavailable', salon: null });
      return;
    }
    if (session.status === 'loading') return;
    if (!userId) {
      setOwner({ status: 'signedOut', salon: null });
      return;
    }

    let cancelled = false;
    setOwner({ status: 'loading', salon: null });
    void loadMySalon(userId).then((result) => {
      if (!cancelled) setOwner(result);
    });

    return () => {
      cancelled = true;
    };
  }, [session.status, userId]);

  // An owner who signs in on the registration screen goes to their own day once
  // their salon is known. Only on the way from "loading": a salon that has
  // just been created on that screen stays there, because the screen goes on
  // to say it is waiting for review.
  const previousOwnerStatus = useRef(owner.status);
  useEffect(() => {
    const before = previousOwnerStatus.current;
    previousOwnerStatus.current = owner.status;
    if (
      before === 'loading' &&
      landsOnDashboard(owner) &&
      state.mode === 'vendor' &&
      state.screen === 'v_onboard' &&
      state.obBack === 'chooser'
    ) {
      dispatch({ type: 'go', screen: 'v_dash' });
    }
  }, [owner, state.mode, state.screen, state.obBack]);

  // The opening chooser is for somebody who has not said which side they are
  // on. Once signed in, the side they last used opens directly next time;
  // signing out forgets it. "Back to start" still reaches the chooser.
  const modeRestored = useRef(false);
  const [modePending, setModePending] = useState(() => storedMode() !== null);
  useEffect(() => {
    if (modeRestored.current) return;
    const settle = () => {
      modeRestored.current = true;
      setModePending(false);
    };
    if (session.status === 'loading') return;
    const saved = storedMode();
    // A link (?claim, ?salon, ?legal) already chose, or nothing was saved.
    if (state.mode !== null || session.status !== 'signedIn' || saved === null) {
      settle();
      return;
    }
    if (saved === 'vendor') {
      if (owner.status === 'loading') return;
      dispatch({
        type: 'pickMode',
        mode: 'vendor',
        ownsSalon: landsOnDashboard(owner),
      });
    } else if (saved === 'admin') {
      if (!session.profile) return;
      dispatch({ type: 'pickMode', mode: session.profile.role === 'admin' ? 'admin' : 'customer' });
    } else {
      dispatch({ type: 'pickMode', mode: 'customer' });
    }
    settle();
  }, [session.status, session.profile, owner, state.mode]);
  // The profile can fail to load; an administrator is not kept waiting on a
  // blank screen for it.
  useEffect(() => {
    if (!modePending) return;
    const timer = window.setTimeout(() => {
      if (!modeRestored.current) {
        modeRestored.current = true;
        setModePending(false);
      }
    }, LOAD_TIMEOUT_MS + 1000);
    return () => window.clearTimeout(timer);
  }, [modePending]);
  useEffect(() => {
    try {
      if (session.status === 'signedOut') window.localStorage.removeItem(MODE_STORAGE_KEY);
      else if (session.status === 'signedIn' && state.mode !== null && modeRestored.current) {
        window.localStorage.setItem(MODE_STORAGE_KEY, state.mode);
      }
    } catch {
      // Not remembered; the chooser shows next time, as before.
    }
  }, [session.status, state.mode, modePending]);

  /**
   * Stores the name the customer gave, and closes the sheet only once it is
   * written — a name that appeared on screen and then vanished on the next
   * profile read would be worse than the sheet staying open.
   */
  const saveMyName = useCallback(
    async (fullName: string): Promise<boolean> => {
      const saved = await session.setProfileName(fullName);
      if (!saved) {
        flash(t.nameNotSaved);
        return false;
      }
      dispatch({ type: 'closeNameSheet' });
      flash(t.nameSaved);
      return true;
    },
    [flash, session, t],
  );

  const customerScreen = state.mode === 'customer' ? state.screen : null;

  useEffect(() => {
    if (!isSupabaseConfigured || !userId) {
      setMyWaitlist({ entries: [], source: 'demo' });
      return;
    }
    let cancelled = false;
    setMyWaitlist({ entries: [], source: 'loading' });
    void loadMyWaitlist().then((result) => {
      if (!cancelled) setMyWaitlist(result);
    });
    return () => {
      cancelled = true;
    };
    // Re-read on every screen change in customer mode: an offer can appear at
    // any moment and there is no notification to announce it.
  }, [userId, customerScreen]);

  const refreshOwner = useCallback(async () => {
    if (!isSupabaseConfigured || !userId) return;
    setOwner(await loadMySalon(userId));
  }, [userId]);

  // The owner's diary. Remote state again, so it sits beside `owner` rather
  // than in the reducer; the reducer holds only which day is selected.
  const [vendorDay, setVendorDay] = useState<VendorDay>({
    appointments: [],
    stats: null,
    source: 'demo',
  });
  const [vendorReviews, setVendorReviews] = useState<VendorReviews>({
    reviews: [],
    source: 'demo',
  });

  // What the salon owes Saloni. Remote state like everything else the database
  // owns, so it sits here rather than in the reducer.
  const [commission, setCommission] = useState<CommissionState>({
    thisMonth: null,
    lastMonth: null,
    source: 'demo',
  });

  // Saloni's own register of salons. Remote state, and asked for only in
  // admin mode — an ordinary customer never issues the query at all, so the
  // 42501 the database would answer is never the usual case.
  const [admin, setAdmin] = useState<AdminState>({ salons: [], source: 'demo' });
  // Bumped after every decision, because the status, the review trail and the
  // counts all change together and re-reading is cheaper than patching a row
  // in five places and getting one of them wrong.
  const [adminNonce, setAdminNonce] = useState(0);

  // The waitlist, both sides of it. Reading is also what advances a lapsed
  // hold — there is no job runner, so the queue moves when somebody looks.
  const [myWaitlist, setMyWaitlist] = useState<MyWaitlist>({ entries: [], source: 'demo' });
  const [salonWaitlist, setSalonWaitlist] = useState<SalonWaitlist>({
    entries: [],
    source: 'demo',
  });

  const ownedSalonId = owner.status === 'live' ? (owner.salon?.id ?? null) : null;

  // The dashboard asks about today; the calendar asks about the day on the
  // strip. Same question, same state — and only one of those screens is ever
  // mounted, so there is nothing to keep in sync.
  const vendorDayOffset =
    state.screen === 'v_calendar' ? state.vDay : state.screen === 'v_dash' ? 0 : null;

  useEffect(() => {
    if (vendorDayOffset == null) return;
    if (!ownedSalonId) {
      // No salon of their own: the portal keeps showing the sample one and
      // SampleDataNotice already says why.
      setVendorDay({ appointments: [], stats: null, source: 'demo' });
      return;
    }

    let cancelled = false;
    setVendorDay({ appointments: [], stats: null, source: 'loading' });
    void loadVendorDay(ownedSalonId, dateAtOffset(vendorDayOffset)).then((result) => {
      if (!cancelled) setVendorDay(result);
    });

    return () => {
      cancelled = true;
    };
  }, [ownedSalonId, vendorDayOffset]);

  useEffect(() => {
    if (state.screen !== 'v_waitlist') return;
    if (!ownedSalonId) {
      setSalonWaitlist({ entries: [], source: 'demo' });
      return;
    }
    let cancelled = false;
    setSalonWaitlist({ entries: [], source: 'loading' });
    void loadSalonWaitlist(ownedSalonId).then((result) => {
      if (!cancelled) setSalonWaitlist(result);
    });
    return () => {
      cancelled = true;
    };
  }, [ownedSalonId, state.screen]);

  useEffect(() => {
    if (state.screen !== 'v_reviews') return;
    if (!ownedSalonId) {
      setVendorReviews({ reviews: [], source: 'demo' });
      return;
    }

    let cancelled = false;
    setVendorReviews({ reviews: [], source: 'loading' });
    void loadSalonReviews(ownedSalonId).then((result) => {
      if (!cancelled) setVendorReviews(result);
    });

    return () => {
      cancelled = true;
    };
  }, [ownedSalonId, state.screen]);

  useEffect(() => {
    if (state.screen !== 'v_earnings') return;
    if (!ownedSalonId) {
      // No salon of their own: there is nothing owed and nothing to show, and
      // a zero would read as a real figure rather than as "not applicable".
      setCommission({ thisMonth: null, lastMonth: null, source: 'demo' });
      return;
    }

    let cancelled = false;
    setCommission({ thisMonth: null, lastMonth: null, source: 'loading' });
    void loadCommission(ownedSalonId).then((result) => {
      if (!cancelled) setCommission(result);
    });

    return () => {
      cancelled = true;
    };
  }, [ownedSalonId, state.screen]);

  useEffect(() => {
    if (state.mode !== 'admin') return;
    let cancelled = false;
    setAdmin({ salons: [], source: 'loading' });
    void loadAdminSalons().then((result) => {
      if (!cancelled) setAdmin(result);
    });
    return () => {
      cancelled = true;
    };
  }, [state.mode, adminNonce]);

  const appointmentFailureText = useCallback(
    (failure: AppointmentFailure): string => {
      const messages: Record<AppointmentFailure, string> = {
        notConfigured: t.apptNoBackend,
        slotTaken: t.apptSlotTaken,
        notAllowed: t.apptNotAllowed,
        network: t.apptFailed,
      };
      return messages[failure];
    },
    [t],
  );

  /** Re-reads the day on screen after a write, so the row reflects the truth. */
  const refreshVendorDay = useCallback(async () => {
    if (!ownedSalonId || vendorDayOffset == null) return;
    setVendorDay(await loadVendorDay(ownedSalonId, dateAtOffset(vendorDayOffset)));
  }, [ownedSalonId, vendorDayOffset]);

  // What the salon has taken off sale for the day being looked at. Remote
  // state, so it lives here rather than in the reducer — the same split the
  // catalogue, the session and the vendor day already follow.
  const [timeBlocks, setTimeBlocks] = useState<TimeBlock[]>([]);

  const refreshTimeBlocks = useCallback(async () => {
    if (!ownedSalonId || vendorDayOffset == null) {
      setTimeBlocks([]);
      return;
    }
    setTimeBlocks(await loadTimeOff(ownedSalonId, dateAtOffset(vendorDayOffset)));
  }, [ownedSalonId, vendorDayOffset]);

  useEffect(() => {
    void refreshTimeBlocks();
  }, [refreshTimeBlocks]);

  // A salon's photographs. Remote state, like everything else the database owns.
  const [photos, setPhotos] = useState<SalonPhoto[]>([]);
  const [photoBusy, setPhotoBusy] = useState(false);

  const refreshPhotos = useCallback(async () => {
    if (!ownedSalonId) {
      setPhotos([]);
      return;
    }
    setPhotos(await loadPhotos(ownedSalonId));
  }, [ownedSalonId]);

  useEffect(() => {
    void refreshPhotos();
  }, [refreshPhotos]);

  const photoFailureText = useCallback(
    (failure: PhotoFailure): string =>
      failure === 'notAnImage' ? t.photoNotAnImage
      : failure === 'tooLarge' ? t.photoTooLarge
      : failure === 'unreadable' ? t.photoUnreadable
      : failure === 'tooBigAfterAll' ? t.photoTooBigAfterAll
      : failure === 'notOwner' ? t.photoNotOwner
      : failure === 'notConfigured' ? t.photoNeedSalon
      : t.photoFailed,
    [t],
  );

  /**
   * Adds a photograph. The first one a salon has becomes its cover, because a
   * salon with pictures and no cover would still show a placeholder tile in the
   * catalogue, which is the whole thing this is meant to fix.
   */
  const addPhoto = useCallback(
    async (file: File, crop?: CropRect) => {
      if (!ownedSalonId) {
        flash(t.photoNeedSalon);
        return;
      }
      setPhotoBusy(true);
      const result = await uploadPhotoRow(ownedSalonId, file, photos.length === 0 ? 'cover' : 'gallery', crop);
      setPhotoBusy(false);
      if ('error' in result) {
        flash(photoFailureText(result.error));
        return;
      }
      await refreshPhotos();
    },
    [flash, ownedSalonId, photoFailureText, photos.length, refreshPhotos, t],
  );

  const removePhoto = useCallback(
    async (photo: SalonPhoto) => {
      const failure = await deletePhotoRow(photo);
      if (failure) {
        flash(photoFailureText(failure));
        return;
      }
      await refreshPhotos();
    },
    [flash, photoFailureText, refreshPhotos],
  );

  /** The owner's description of a photograph, in both languages (0026). */
  const describePhoto = useCallback(
    async (photoId: string, altEn: string, altAr: string): Promise<boolean> => {
      const failure = await describePhotoRow(photoId, altEn, altAr);
      if (failure) {
        flash(photoFailureText(failure));
        return false;
      }
      await refreshPhotos();
      flash(isArabic ? 'حُفظ الوصف' : 'Description saved');
      return true;
    },
    [flash, isArabic, photoFailureText, refreshPhotos],
  );

  const setCoverPhoto = useCallback(
    async (photoId: string) => {
      if (!ownedSalonId) return;
      const failure = await makeCoverRow(ownedSalonId, photoId);
      if (failure) {
        flash(photoFailureText(failure));
        return;
      }
      await refreshPhotos();
    },
    [flash, ownedSalonId, photoFailureText, refreshPhotos],
  );

  const timeOffFailureText = useCallback(
    (failure: TimeOffFailure): string =>
      failure === 'invalidRange' ? t.blockBadRange
      : failure === 'notOwner' ? t.blockNotOwner
      : failure === 'notConfigured' ? t.blockNeedSalon
      : t.blockFailed,
    [t],
  );

  /** Takes a period off sale. The database stops offering it immediately. */
  const blockTime = useCallback(
    async (staffId: string | null, startsAt: Date, endsAt: Date, reason: string) => {
      if (!ownedSalonId) {
        flash(t.blockNeedSalon);
        return;
      }
      dispatch({ type: 'setBlockSaving', saving: true });
      const failure = await blockTimeRow({
        salonId: ownedSalonId,
        staffId,
        startsAt,
        endsAt,
        reason,
      });
      dispatch({ type: 'setBlockSaving', saving: false });
      if (failure) {
        flash(timeOffFailureText(failure));
        return;
      }
      dispatch({ type: 'closeBlockSheet' });
      // The day is reloaded too: a block does not change appointments, but the
      // figures it feeds — occupancy especially — are computed from the hours
      // actually on sale.
      await Promise.all([refreshTimeBlocks(), refreshVendorDay()]);
      flash(t.blockSaved);
    },
    [flash, ownedSalonId, refreshTimeBlocks, refreshVendorDay, t, timeOffFailureText],
  );

  const walkInFailureText = useCallback(
    (failure: WalkInFailure): string =>
      failure === 'needName' ? t.walkInNeedName
      : failure === 'noSuchService' ? t.walkInNeedService
      : failure === 'noStaffFree' ? t.walkInNobodyFree
      : failure === 'slotTaken' ? t.walkInChairTaken
      : failure === 'notAllowed' ? t.walkInNotAllowed
      : failure === 'notConfigured' ? t.blockNeedSalon
      : t.walkInFailed,
    [t],
  );

  /**
   * The salon's own booking, for somebody with no account. The customer-facing
   * gate does not move: this writes through create_walkin_booking(), which
   * refuses anybody but the salon's owner, and nothing here lets a visitor
   * create a booking.
   */
  const addWalkIn = useCallback(
    async (draft: Omit<WalkInDraft, 'salonId'>) => {
      if (!ownedSalonId) {
        flash(t.blockNeedSalon);
        return;
      }
      dispatch({ type: 'setWalkInSaving', saving: true });
      const result = await createWalkIn({ ...draft, salonId: ownedSalonId });
      dispatch({ type: 'setWalkInSaving', saving: false });
      if ('error' in result) {
        flash(walkInFailureText(result.error));
        return;
      }
      dispatch({ type: 'closeWalkInSheet' });
      // The figures move with it: a walk-in is a booking, so "Booked today",
      // the value booked and occupancy all change the moment it is written.
      await refreshVendorDay();
      flash(`${t.walkInSaved} · ${result.reference}`);
    },
    [flash, ownedSalonId, refreshVendorDay, t, walkInFailureText],
  );

  /** Puts it back on sale. */
  const unblockTime = useCallback(
    async (id: string) => {
      const failure = await unblockTimeRow(id);
      if (failure) {
        flash(timeOffFailureText(failure));
        return;
      }
      await Promise.all([refreshTimeBlocks(), refreshVendorDay()]);
      flash(t.blockFreed);
    },
    [flash, refreshTimeBlocks, refreshVendorDay, t, timeOffFailureText],
  );

  /**
   * Moves an appointment through the salon's lifecycle. Which moves are
   * legitimate is settled by the database (0006's status trigger), not here —
   * this offers them and reports back what Postgres said.
   */
  const setAppointment = useCallback(
    async (bookingId: string, status: AppointmentStatus) => {
      const failure = await setAppointmentStatus(bookingId, status);
      if (failure) {
        flash(appointmentFailureText(failure));
        return;
      }
      dispatch({ type: 'closeAppointment' });
      await refreshVendorDay();
      flash(t.apptUpdated);
    },
    [appointmentFailureText, flash, refreshVendorDay, t],
  );

  /** Hands an appointment to a different specialist, or back to anyone free. */
  const reassignTo = useCallback(
    async (bookingId: string, staffId: string | null) => {
      const failure = await reassignAppointment(bookingId, staffId);
      if (failure) {
        // Nearly always "that person is already booked then", which is why it
        // has its own message rather than a generic failure.
        flash(appointmentFailureText(failure));
        return;
      }
      dispatch({ type: 'closeAppointment' });
      await refreshVendorDay();
      flash(t.apptUpdated);
    },
    [appointmentFailureText, flash, refreshVendorDay, t],
  );

  /** Answers a review, through the 0007 function rather than a table write. */
  const answerReview = useCallback(
    async (reviewId: string, reply: string): Promise<boolean> => {
      const failure = await replyToReview(reviewId, reply);
      if (failure) {
        flash(appointmentFailureText(failure));
        return false;
      }
      if (ownedSalonId) setVendorReviews(await loadSalonReviews(ownedSalonId));
      flash(t.replySaved);
      return true;
    },
    [appointmentFailureText, flash, ownedSalonId, t],
  );


  const ownerFailureText = useCallback(
    (failure: OwnerWriteFailure): string => {
      const messages: Record<OwnerWriteFailure, { en: string; ar: string }> = {
        notConfigured: {
          en: 'Not saved — no database is connected.',
          ar: 'لم يُحفظ — لا توجد قاعدة بيانات متصلة.',
        },
        notOwner: {
          en: 'Only the salon’s owner can change this.',
          ar: 'مالك الصالون وحده يمكنه تغيير هذا.',
        },
        invalid: {
          en: 'Those times don’t work — closing must come after opening.',
          ar: 'الأوقات غير صحيحة — يجب أن يكون الإغلاق بعد الافتتاح.',
        },
        network: {
          en: 'Could not save. Check your connection and try again.',
          ar: 'تعذّر الحفظ. تحقق من الاتصال وحاول مرة أخرى.',
        },
      };
      return isArabic ? messages[failure].ar : messages[failure].en;
    },
    [isArabic],
  );

  /** Changes how far apart the booking screen's offered times sit. */
  const setSlotStep = useCallback(
    async (minutes: number) => {
      if (!owner.salon) return;
      const failure = await saveSlotStep(owner.salon.id, minutes);
      if (failure) {
        flash(ownerFailureText(failure));
        return;
      }
      await refreshOwner();
      flash(isArabic ? 'تم حفظ المواعيد ✓' : 'Booking interval saved ✓');
    },
    [flash, isArabic, owner.salon, ownerFailureText, refreshOwner],
  );

  /** Turns the salon's waitlist on or off. */
  const setWaitlistEnabled = useCallback(
    async (enabled: boolean) => {
      if (!owner.salon) return;
      const failure = await saveWaitlistEnabled(owner.salon.id, enabled);
      if (failure) {
        flash(ownerFailureText(failure));
        return;
      }
      await refreshOwner();
      flash(
        enabled
          ? isArabic
            ? 'قائمة الانتظار مفعّلة ✓'
            : 'Waitlist on ✓'
          : isArabic
            ? 'قائمة الانتظار موقوفة'
            : 'Waitlist off',
      );
    },
    [flash, isArabic, owner.salon, ownerFailureText, refreshOwner],
  );

  /** Replaces one weekday's opening hours, or closes the day entirely. */
  const setDayHours = useCallback(
    async (day: DayHours) => {
      if (!owner.salon) return;
      const failure = await saveDayHours(owner.salon.id, day);
      if (failure) {
        flash(ownerFailureText(failure));
        return;
      }
      await refreshOwner();
      flash(isArabic ? 'تم حفظ ساعات العمل ✓' : 'Opening hours saved ✓');
    },
    [flash, isArabic, owner.salon, ownerFailureText, refreshOwner],
  );

  /**
   * Registers the salon and opens its portal. Returns true on success so the
   * form can clear itself; the failure is already on screen either way.
   */
  const registerSalon = useCallback(
    async (draft: SalonDraft): Promise<boolean> => {
      if (!userId) {
        // A salon row must belong to somebody, so ask who first.
        dispatch({ type: 'openAuth', reason: 'vendor' });
        return false;
      }

      const result = await createSalon(userId, draft);
      if ('error' in result) {
        const messages: Record<RegisterFailure, { en: string; ar: string }> = {
          notConfigured: {
            en: 'Not saved — no database is connected.',
            ar: 'لم يُحفظ — لا توجد قاعدة بيانات متصلة.',
          },
          notSignedIn: {
            en: 'Sign in first, so the salon belongs to your account.',
            ar: 'سجّل الدخول أولاً ليكون الصالون تابعاً لحسابك.',
          },
          missingName: {
            en: 'The salon needs a name in both English and Arabic.',
            ar: 'يحتاج الصالون إلى اسم بالعربية والإنجليزية.',
          },
          missingCr: {
            en: 'Your commercial registration number is required.',
            ar: 'رقم السجل التجاري مطلوب.',
          },
          badMapsUrl: {
            en: 'The location link must be a Google Maps link — use Share in Google Maps and copy it.',
            ar: 'رابط الموقع يجب أن يكون من خرائط Google — استخدم «مشاركة» في الخرائط وانسخه.',
          },
          alreadyOwns: {
            en: 'This account already has a salon.',
            ar: 'هذا الحساب يملك صالوناً بالفعل.',
          },
          crTaken: {
            en: 'That commercial registration number is already registered on Saloni. If it is yours, contact Saloni and we will sort it out.',
            ar: 'رقم السجل التجاري هذا مسجّل مسبقاً في صالوني. إن كان رقمك فتواصل مع صالوني وسنحلّ الأمر.',
          },
          network: {
            en: 'Could not register the salon. Check your connection and try again.',
            ar: 'تعذّر تسجيل الصالون. تحقق من الاتصال وحاول مرة أخرى.',
          },
        };
        const message = messages[result.error];
        flash(isArabic ? message.ar : message.en);
        return false;
      }

      await refreshOwner();
      dispatch({ type: 'go', screen: 'v_dash' });
      flash(
        isArabic
          ? 'تم تسجيل صالونك ✓ سيظهر للعملاء بعد التحقق.'
          : 'Salon registered ✓ It appears to customers once verified.',
      );
      return true;
    },
    [flash, isArabic, refreshOwner, userId],
  );

  const catalogFailureText = useCallback(
    (failure: CatalogFailure): string => {
      const messages: Record<CatalogFailure, { en: string; ar: string }> = {
        notConfigured: {
          en: 'Not saved — no database is connected.',
          ar: 'لم يُحفظ — لا توجد قاعدة بيانات متصلة.',
        },
        missingName: {
          en: 'A name in both English and Arabic is needed.',
          ar: 'الاسم مطلوب بالعربية والإنجليزية.',
        },
        badDuration: {
          en: 'How long does it take? Anything from 5 minutes to 10 hours.',
          ar: 'كم تستغرق؟ من 5 دقائق حتى 10 ساعات.',
        },
        badPrice: {
          en: 'The price needs to be a number, and not below zero.',
          ar: 'يجب أن يكون السعر رقماً غير سالب.',
        },
        badDiscount: {
          en: 'A discount runs from 0 to 100 per cent.',
          ar: 'الخصم بين 0 و100 بالمئة.',
        },
        notOwner: {
          en: 'Only the salon’s owner can change this.',
          ar: 'مالك الصالون وحده يمكنه تغيير هذا.',
        },
        network: {
          en: 'Could not save. Check your connection and try again.',
          ar: 'تعذّر الحفظ. تحقق من الاتصال وحاول مرة أخرى.',
        },
      };
      return isArabic ? messages[failure].ar : messages[failure].en;
    },
    [isArabic],
  );

  /** Runs one catalogue write, then reloads so the screen shows what was saved. */
  const catalogWrite = useCallback(
    async (
      run: () => Promise<CatalogFailure | null>,
      done: { en: string; ar: string },
    ): Promise<boolean> => {
      const failure = await run();
      if (failure) {
        flash(catalogFailureText(failure));
        return false;
      }
      await refreshOwner();
      flash(isArabic ? done.ar : done.en);
      return true;
    },
    [catalogFailureText, flash, isArabic, refreshOwner],
  );

  const saveService = useCallback(
    (draft: ServiceDraft, serviceId?: string) => {
      const salonId = owner.salon?.id;
      if (!salonId) return Promise.resolve(false);
      return catalogWrite(
        () =>
          serviceId
            ? updateService(salonId, serviceId, draft)
            : addService(salonId, draft),
        serviceId
          ? { en: 'Service updated ✓', ar: 'تم تحديث الخدمة ✓' }
          : { en: 'Service added ✓', ar: 'تمت إضافة الخدمة ✓' },
      );
    },
    [catalogWrite, owner.salon?.id],
  );

  /** Archived, never deleted — bookings reference the service they were made at. */
  const removeService = useCallback(
    (serviceId: string) =>
      catalogWrite(() => archiveService(serviceId), {
        en: 'Service removed from your menu ✓',
        ar: 'تمت إزالة الخدمة من قائمتك ✓',
      }),
    [catalogWrite],
  );

  const toggleServiceLive = useCallback(
    (serviceId: string, isActive: boolean) =>
      catalogWrite(
        () => setServiceActive(serviceId, isActive),
        isActive
          ? { en: 'Service is live ✓', ar: 'الخدمة مباشرة ✓' }
          : { en: 'Service hidden from customers ✓', ar: 'تم إخفاء الخدمة عن العملاء ✓' },
      ),
    [catalogWrite],
  );

  const saveStaff = useCallback(
    (draft: StaffDraft, staffId?: string) => {
      const salonId = owner.salon?.id;
      if (!salonId) return Promise.resolve(false);
      return catalogWrite(
        () => (staffId ? updateStaff(salonId, staffId, draft) : addStaff(salonId, draft)),
        staffId
          ? { en: 'Team member updated ✓', ar: 'تم تحديث بيانات العضو ✓' }
          : { en: 'Team member added ✓', ar: 'تمت إضافة عضو للفريق ✓' },
      );
    },
    [catalogWrite, owner.salon?.id],
  );

  const removeStaff = useCallback(
    (staffId: string) =>
      catalogWrite(() => archiveStaff(staffId), {
        en: 'Team member removed ✓',
        ar: 'تمت إزالة العضو ✓',
      }),
    [catalogWrite],
  );

  /**
   * Saves the business profile. Verification is not among the fields, and the
   * owner has no privilege on those columns either way — see migration 0004.
   */
  const saveBusinessProfile = useCallback(
    async (draft: SalonDraft): Promise<boolean> => {
      const salonId = owner.salon?.id;
      if (!salonId) return false;

      const failure = await saveProfile(salonId, draft);
      if (failure) {
        const messages: Partial<Record<RegisterFailure, { en: string; ar: string }>> = {
          notConfigured: {
            en: 'Not saved — no database is connected.',
            ar: 'لم يُحفظ — لا توجد قاعدة بيانات متصلة.',
          },
          missingName: {
            en: 'The salon needs a name in both English and Arabic.',
            ar: 'يحتاج الصالون إلى اسم بالعربية والإنجليزية.',
          },
          missingCr: {
            en: 'Your commercial registration number is required.',
            ar: 'رقم السجل التجاري مطلوب.',
          },
          badMapsUrl: {
            en: 'The location link must be a Google Maps link — use Share in Google Maps and copy it.',
            ar: 'رابط الموقع يجب أن يكون من خرائط Google — استخدم «مشاركة» في الخرائط وانسخه.',
          },
          crTaken: {
            en: 'That commercial registration number is already registered on Saloni. If it is yours, contact Saloni and we will sort it out.',
            ar: 'رقم السجل التجاري هذا مسجّل مسبقاً في صالوني. إن كان رقمك فتواصل مع صالوني وسنحلّ الأمر.',
          },
        };
        const message = messages[failure] ?? {
          en: 'Could not save. Check your connection and try again.',
          ar: 'تعذّر الحفظ. تحقق من الاتصال وحاول مرة أخرى.',
        };
        flash(isArabic ? message.ar : message.en);
        return false;
      }

      await refreshOwner();
      flash(isArabic ? 'تم حفظ بيانات العمل ✓' : 'Business details saved ✓');
      return true;
    },
    [flash, isArabic, owner.salon?.id, refreshOwner],
  );

  // A signed-in customer's language belongs to their account, not to this
  // browser, so it follows them to a new phone. The ref remembers what has
  // already been reconciled for this account — without it the write-back would
  // race the adoption and immediately overwrite the stored choice with
  // whatever this browser happened to be set to.
  const adopted = useRef<{ id: string; locale: Lang } | null>(null);
  useEffect(() => {
    if (!profile) {
      // Cleared on sign-out, so signing back in adopts afresh.
      adopted.current = null;
      return;
    }
    if (adopted.current?.id !== profile.id) {
      adopted.current = { id: profile.id, locale: profile.locale };
      dispatch({ type: 'setLang', lang: profile.locale });
      return;
    }
    if (state.lang !== adopted.current.locale) {
      adopted.current = { id: profile.id, locale: state.lang };
      setProfileLocale(state.lang);
    }
  }, [profile, setProfileLocale, state.lang]);

  const requestPasscode = useCallback(() => {
    const { channel, identifier, pending } = state.authForm;
    if (pending) return;
    const normalized = normalizeIdentifier(channel, identifier);
    if (!normalized) {
      const code = channel === 'phone' ? 'invalidPhone' : 'invalidEmail';
      dispatch({ type: 'authFailed', failure: { code } });
      return;
    }
    dispatch({ type: 'authPending' });
    void sendPasscode(channel, normalized).then((failure) => {
      if (failure) dispatch({ type: 'authFailed', failure });
      else dispatch({ type: 'authCodeSent', identifier: normalized, at: Date.now() });
    });
  }, [state.authForm]);

  const submitPasscode = useCallback(() => {
    const { channel, identifier, code, pending } = state.authForm;
    if (pending) return;
    const normalized = normalizeIdentifier(channel, identifier);
    if (!normalized) {
      dispatch({ type: 'authEditIdentifier' });
      return;
    }
    if (code.length !== CODE_LENGTH) {
      dispatch({ type: 'authFailed', failure: { code: 'invalidCode' } });
      return;
    }
    dispatch({ type: 'authPending' });
    void verifyPasscode(channel, normalized, code).then((failure) => {
      if (failure) {
        dispatch({ type: 'authFailed', failure });
        return;
      }
      dispatch({ type: 'authSucceeded' });
      flash(isArabic ? 'تم تسجيل الدخول ✓' : 'Signed in ✓');
    });
  }, [flash, isArabic, state.authForm]);

  /**
   * Deletes the signed-in account for good — the store requirement, and the
   * only destructive thing a customer can do in Saloni.
   *
   * The sheet stays open on a refusal, so the reason is read next to the button
   * that caused it; on success it closes and the session ends with the account,
   * because every request made after this point would fail in a way nothing on
   * screen could explain.
   */
  const deleteAccount = useCallback(async () => {
    dispatch({ type: 'setDeleteSaving', saving: true });
    const failure = await deleteAccountRow();
    dispatch({ type: 'setDeleteSaving', saving: false });

    if (failure) {
      const said: Record<DeleteAccountFailure, string> = {
        ownsSalon: t.deleteOwner,
        notSignedIn: t.authSignIn,
        notConfigured: t.deleteFailed,
        network: t.deleteFailed,
      };
      flash(said[failure]);
      return;
    }

    dispatch({ type: 'closeDeleteSheet' });
    flash(t.deleteDone);
  }, [flash, t]);

  /**
   * Closes the salon this account owns, which is what releases the account so
   * it can then be deleted — the store requirement 0016 could not satisfy on
   * its own. The sheet stays open on a refusal so the reason is read beside
   * the button that caused it, exactly as deleting an account does.
   */
  const closeMySalon = useCallback(async () => {
    const salonId = owner.salon?.id;
    if (!salonId) return;

    dispatch({ type: 'setCloseSaving', saving: true });
    const failure = await closeSalonRow(salonId);
    dispatch({ type: 'setCloseSaving', saving: false });

    if (failure) {
      const said: Record<CloseSalonFailure, string> = {
        notOwner: t.closeNotOwner,
        alreadyClosed: t.closeAlready,
        notConfigured: t.closeFailed,
        network: t.closeFailed,
      };
      flash(said[failure]);
      return;
    }

    dispatch({ type: 'closeCloseSheet' });
    // The portal is re-read rather than patched: this account no longer owns
    // a salon, and every vendor screen derives from that one fact.
    await refreshOwner();
    dispatch({ type: 'go', screen: 'v_more' });
    flash(t.closeDone);
  }, [flash, owner.salon?.id, refreshOwner, t]);

  // ---------------------------------------------------------------------------
  // The back office
  //
  // Each of these does the same three things: call the guarded function, say
  // what happened in the viewer's own language, and re-read the register. The
  // failures are named rather than generic because "that didn't work" is the
  // least useful thing to tell somebody holding a decision about a business.
  // ---------------------------------------------------------------------------

  const adminFailureText = useCallback(
    (failure: AdminFailure): string => {
      const said: Record<AdminFailure, string> = {
        notAdmin: t.adminNotAdmin,
        needsVerify: t.adminNeedsVerify,
        needsReason: t.adminNeedsReason,
        closed: t.adminAlreadyClosed,
        range: t.adminRateRange,
        network: t.adminFailed,
      };
      return said[failure];
    },
    [t],
  );

  const runAdmin = useCallback(
    async (work: () => Promise<AdminFailure | null>, done: string): Promise<boolean> => {
      const failure = await work();
      if (failure) {
        flash(adminFailureText(failure));
        return false;
      }
      setAdminNonce((n) => n + 1);
      flash(done);
      return true;
    },
    [adminFailureText, flash],
  );

  const adminVerify = useCallback(
    (salonId: string, verified: boolean) =>
      runAdmin(
        () => verifySalon(salonId, verified),
        verified ? t.adminVerifiedDone : t.adminUnverifiedDone,
      ),
    [runAdmin, t],
  );

  const adminPublish = useCallback(
    (salonId: string, published: boolean) =>
      runAdmin(
        () => publishSalon(salonId, published),
        published ? t.adminPublishedDone : t.adminUnpublishedDone,
      ),
    [runAdmin, t],
  );

  const adminReject = useCallback(
    async (salonId: string, reason: string) => {
      dispatch({ type: 'setAdminSaving', saving: true });
      const ok = await runAdmin(() => rejectSalon(salonId, reason), t.adminRejectedDone);
      dispatch({ type: 'setAdminSaving', saving: false });
      if (ok) dispatch({ type: 'closeAdminReason' });
      return ok;
    },
    [runAdmin, t],
  );

  const adminClose = useCallback(
    async (salonId: string, reason: string) => {
      dispatch({ type: 'setAdminSaving', saving: true });
      const ok = await runAdmin(() => closeSalonAsAdmin(salonId, reason), t.adminClosedDone);
      dispatch({ type: 'setAdminSaving', saving: false });
      if (ok) dispatch({ type: 'closeAdminReason' });
      return ok;
    },
    [runAdmin, t],
  );

  const adminSetRate = useCallback(
    async (salonId: string, bps: number) => {
      const ok = await runAdmin(() => setSalonCommission(salonId, bps), t.adminRateDone);
      if (ok) dispatch({ type: 'setAdminRateForm', value: null });
      return ok;
    },
    [runAdmin, t],
  );

  const signOut = useCallback(() => {
    void endSession().then(() => flash(isArabic ? 'تم تسجيل الخروج' : 'Signed out'));
  }, [endSession, flash, isArabic]);

  // ---------------------------------------------------------------------------
  // Talking to a person (0025). Remote state, like the waitlist: the list of
  // conversations for whichever side this person is on in the current mode,
  // and the messages of the one on screen. Who may read and write what is the
  // database's to decide; this only decides what to ask for.
  // ---------------------------------------------------------------------------

  // Which inbox this mode reads. A salon owner's inbox is their salon's; an
  // administrator's is Saloni's support threads; anybody else has their own.
  const inboxRole: 'customer' | 'salon' | 'support' | null = !userId
    ? null
    : state.mode === 'customer'
      ? 'customer'
      : state.mode === 'vendor'
        ? ownedSalonId
          ? 'salon'
          : null
        : state.mode === 'admin' && profile?.role === 'admin'
          ? 'support'
          : null;

  const [inbox, setInbox] = useState<Inbox>({ items: [], source: 'demo' });
  const [inboxNonce, setInboxNonce] = useState(0);
  const [thread, setThread] = useState<Thread>({ messages: [], source: 'demo' });
  const [threadNonce, setThreadNonce] = useState(0);

  // The screens that show the inbox, or a count of what is unread in it.
  // Elsewhere nothing is asked, so browsing the catalogue costs no queries.
  const showsInbox = (
    [
      'inbox', 'profile', 'bot', 'home', 'bookings',
      'v_inbox', 'v_more', 'v_dash',
      'a_inbox', 'a_queue',
    ] as string[]
  ).includes(state.screen);
  const onInboxScreen = state.screen === 'inbox' || state.screen === 'v_inbox' || state.screen === 'a_inbox';
  const onThreadScreen =
    state.screen === 'chat' || state.screen === 'v_thread' || state.screen === 'a_thread';
  const customerFallback = useMemo(() => ({ en: 'Customer', ar: 'عميلة' }), []);

  useEffect(() => {
    if (!inboxRole) {
      setInbox({ items: [], source: 'demo' });
      return;
    }
    if (!showsInbox) return;
    let cancelled = false;
    const read = () =>
      void loadInbox(inboxRole, customerFallback).then((result) => {
        if (!cancelled) setInbox(result);
      });
    read();
    // Re-read while the list itself is open, so a reply arriving shows up
    // without anybody pulling to refresh. There is no realtime channel.
    const timer = onInboxScreen ? setInterval(read, 15000) : undefined;
    return () => {
      cancelled = true;
      if (timer) clearInterval(timer);
    };
  }, [customerFallback, inboxNonce, inboxRole, onInboxScreen, showsInbox]);

  const threadId = state.thread?.conversationId ?? null;

  // Which conversation `thread` holds, so re-reading the same one keeps it on
  // screen while opening a different one starts from "loading" — never from
  // another conversation's messages, and never from an empty "live" that
  // would hide a failure behind it.
  const loadedThread = useRef<string | null>(null);

  useEffect(() => {
    if (!onThreadScreen || !threadId || !userId) {
      loadedThread.current = null;
      setThread({ messages: [], source: 'demo' });
      return;
    }
    let cancelled = false;
    if (loadedThread.current !== threadId) {
      loadedThread.current = threadId;
      setThread({ messages: [], source: 'loading' });
    }
    const read = () =>
      void loadThread(threadId).then((result) => {
        if (cancelled) return;
        // A failed re-read keeps what is already on screen rather than
        // blanking a conversation somebody is in the middle of.
        setThread((current) =>
          result.source === 'error' && current.source === 'live' ? current : result,
        );
      });
    read();
    const timer = setInterval(read, 6000);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [onThreadScreen, threadId, threadNonce, userId]);

  const messageFailureText = useCallback(
    (failure: MessageFailure): string => {
      const messages: Record<MessageFailure, { en: string; ar: string }> = {
        signedOut: { en: 'Sign in to send a message.', ar: 'سجّل الدخول لإرسال رسالة.' },
        closed: {
          en: 'This salon is no longer taking messages.',
          ar: 'هذا الصالون لم يعد يستقبل الرسائل.',
        },
        ownSalon: {
          en: 'This is your own salon — its messages are in your portal.',
          ar: 'هذا صالونك — رسائله في بوابتك.',
        },
        tooMany: {
          en: 'That’s a lot of messages in a short time. Please wait a few minutes.',
          ar: 'رسائل كثيرة في وقت قصير. انتظر بضع دقائق من فضلك.',
        },
        length: {
          en: 'A message is up to 1000 characters.',
          ar: 'الرسالة حتى ١٠٠٠ حرف.',
        },
        noBackend: {
          en: 'Messages need the live app — this is sample data.',
          ar: 'الرسائل تحتاج التطبيق الفعلي — هذه بيانات تجريبية.',
        },
        failed: { en: 'The message didn’t send. Try again.', ar: 'لم تُرسل الرسالة. حاول مرة أخرى.' },
      };
      return messages[failure][isArabic ? 'ar' : 'en'];
    },
    [isArabic],
  );

  /**
   * Opens the conversation with a salon — or with Saloni when `salonId` is
   * null — continuing the existing thread if there is one. Nothing is created
   * until the first message is sent.
   */
  const openSalonChat = useCallback(
    async (salonId: string | null, options: { from: CustomerScreen; draft?: string }) => {
      const known = catalog.salons.find((candidate) => candidate.id === salonId);
      const fromBookings = [...upcomingBookings, ...pastBookings].find(
        (booking) => booking.salonId === salonId,
      );
      const base = {
        conversationId: null as string | null,
        salonId,
        name: salonId ? (known?.name ?? fromBookings?.salon ?? '') : 'Saloni support',
        nameAr: salonId ? (known?.ar ?? fromBookings?.salonAr ?? '') : 'دعم صالوني',
        canReply: true,
      };
      // Find the thread this customer already has with them, if any, so the
      // history is there rather than a blank page that turns into it later.
      let existing = inbox.items.find((item) => item.salonId === salonId);
      if (!existing && userId && state.mode === 'customer') {
        const fresh = await loadInbox('customer', customerFallback);
        if (fresh.source === 'live') {
          setInbox(fresh);
          existing = fresh.items.find((item) => item.salonId === salonId);
        }
      }
      dispatch({
        type: 'openThread',
        screen: 'chat',
        from: options.from,
        draft: options.draft,
        thread: existing
          ? {
              ...base,
              conversationId: existing.id,
              name: existing.name || base.name,
              nameAr: existing.nameAr || base.nameAr,
              canReply: existing.canReply,
            }
          : base,
      });
    },
    [catalog.salons, customerFallback, inbox.items, pastBookings, state.mode, upcomingBookings, userId],
  );

  /** Opens a conversation from an inbox list, in whichever mode. */
  const openInboxThread = useCallback(
    (conversationId: string) => {
      const item = inbox.items.find((candidate) => candidate.id === conversationId);
      if (!item) return;
      dispatch({
        type: 'openThread',
        screen: state.mode === 'vendor' ? 'v_thread' : state.mode === 'admin' ? 'a_thread' : 'chat',
        from: state.mode === 'customer' ? 'inbox' : undefined,
        thread: {
          conversationId: item.id,
          salonId: item.salonId,
          name: item.name,
          nameAr: item.nameAr,
          canReply: item.canReply,
        },
      });
    },
    [inbox.items, state.mode],
  );

  const sendThreadMessage = useCallback(async () => {
    const text = state.threadInput.trim();
    const current = state.thread;
    if (!text || !current || state.threadSending) return;
    if (!userId) {
      // The words stay in the box, so signing in loses nothing.
      dispatch({ type: 'openAuth', reason: 'message' });
      return;
    }
    dispatch({ type: 'setThreadSending', sending: true });
    let failure: MessageFailure | null = null;
    if (current.conversationId) {
      failure = await postMessage(current.conversationId, text);
    } else {
      const started = await startConversation(current.salonId, text);
      if ('failure' in started) failure = started.failure;
      else dispatch({ type: 'threadStarted', conversationId: started.conversationId });
    }
    if (failure) {
      dispatch({ type: 'setThreadSending', sending: false });
      if (failure === 'signedOut') dispatch({ type: 'openAuth', reason: 'message' });
      else flash(messageFailureText(failure));
      return;
    }
    dispatch({ type: 'threadSent' });
    setThreadNonce((n) => n + 1);
    setInboxNonce((n) => n + 1);
  }, [flash, messageFailureText, state.thread, state.threadInput, state.threadSending, userId]);

  // The assistant. Everything it says comes from ./assistant.ts; what lives
  // here is only what it needs from the rest of the app — which salons this
  // customer could mean when they ask for a person.
  const handoffMessage = useCallback((): AssistantMessage => {
    const candidates: { id: string; en: string; ar: string }[] = [];
    const add = (id: string | undefined, en: string, ar: string) => {
      if (id && en && !candidates.some((c) => c.id === id)) candidates.push({ id, en, ar });
    };
    // The salon they were looking at when they opened the assistant first,
    // then the salons they have appointments with — the ones a question is
    // most likely to be about.
    if (['salon', 'staff', 'time', 'pay', 'reviews', 'confirm'].includes(state.retScreen) && salon) {
      add(salon.id, salon.name, salon.ar);
    }
    for (const booking of [...upcomingBookings, ...pastBookings]) {
      add(booking.salonId, booking.salon, booking.salonAr);
    }
    // And the salons they are already talking to, if any can still answer.
    for (const item of inbox.items) {
      if (item.salonId && item.canReply) add(item.salonId, item.name, item.nameAr);
    }
    const salons = candidates.slice(0, 3);
    const actions: AssistantAction[] = [
      ...salons.map((c) => ({
        kind: 'reach' as const,
        salonId: c.id,
        label: { en: c.en, ar: c.ar },
      })),
      { kind: 'reach', salonId: null, label: { en: 'Saloni’s team', ar: 'فريق صالوني' } },
    ];
    if (inbox.items.length > 0) {
      actions.push({ kind: 'inbox', label: { en: 'My messages', ar: 'رسائلي' } });
    }
    return {
      who: 'bot',
      say: salons.length
        ? {
            en: 'Who would you like to reach? A salon answers anything about your visit there; Saloni’s team answers anything about the app, or a complaint about a salon. They reply here, and you’ll find the conversation under Profile → Messages.',
            ar: 'مع من تحب تتواصل؟ الصالون يجيب عن كل ما يخص زيارتك له؛ وفريق صالوني يجيب عن التطبيق أو أي شكوى على صالون. الرد يصلك هنا، وتجد المحادثة في حسابي ← الرسائل.',
          }
        : {
            en: 'Saloni’s team can help with anything about the app, or a complaint about a salon, and replies here. To ask a particular salon something, open its page and tap “Message”.',
            ar: 'فريق صالوني يساعدك في أي شيء يخص التطبيق أو شكوى على صالون، والرد يصلك هنا. لسؤال صالون معيّن، افتح صفحته واضغط «مراسلة».',
          },
      actions,
    };
  }, [inbox.items, pastBookings, salon, state.retScreen, upcomingBookings]);

  const replyFor = useCallback(
    (topic: TopicKey | null, message: AssistantMessage) =>
      topic === 'person' ? handoffMessage() : message,
    [handoffMessage],
  );

  const sendBot = useCallback(() => {
    const text = state.botInput.trim();
    if (!text) return;
    dispatch({ type: 'sendBot' });
    const { topic, message } = answerFor(text);
    const reply = replyFor(topic, message);
    later(() => dispatch({ type: 'pushBot', message: reply }), REPLY_DELAY.bot);
  }, [later, replyFor, state.botInput]);

  const pickBotTopic = useCallback(
    (key: TopicKey) => {
      const topic = TOPICS.find((candidate) => candidate.key === key);
      if (!topic) return;
      dispatch({ type: 'pushBot', message: { who: 'me', text: topic.label[isArabic ? 'ar' : 'en'] } });
      const reply = replyFor(key, answerForTopic(key));
      later(() => dispatch({ type: 'pushBot', message: reply }), REPLY_DELAY.bot);
    },
    [isArabic, later, replyFor],
  );

  const runBotAction = useCallback(
    (action: AssistantAction) => {
      switch (action.kind) {
        case 'go':
          if (action.screen === 'legal') dispatch({ type: 'openLegal', tab: 'privacy' });
          else dispatch({ type: 'go', screen: action.screen });
          return;
        case 'topic':
          pickBotTopic(action.key);
          return;
        case 'handoff':
          dispatch({ type: 'pushBot', message: { who: 'me', text: action.label[isArabic ? 'ar' : 'en'] } });
          later(() => dispatch({ type: 'pushBot', message: handoffMessage() }), REPLY_DELAY.bot);
          return;
        case 'reach':
          // What they asked the assistant goes with them, ready to send — it
          // is theirs to edit or delete, and nothing is sent until they do.
          void openSalonChat(action.salonId, { from: 'bot', draft: state.botQuestion });
          return;
        case 'inbox':
          dispatch({ type: 'openConversation', target: 'inbox', from: 'bot' });
          return;
      }
    },
    [handoffMessage, isArabic, later, openSalonChat, pickBotTopic, state.botQuestion],
  );

  const unreadMessages = inbox.items.filter((item) => item.unread).length;

  // ---------------------------------------------------------------------------
  // Saved salons (0027), on the account. Remote state like the inbox; the
  // heart updates at once and goes back if the database says no.
  // ---------------------------------------------------------------------------
  const [savedIds, setSavedIds] = useState<string[]>([]);

  useEffect(() => {
    if (!userId) {
      setSavedIds([]);
      return;
    }
    let cancelled = false;
    void loadSaved().then((ids) => {
      if (!cancelled && ids) setSavedIds(ids);
    });
    return () => {
      cancelled = true;
    };
  }, [userId]);

  const toggleSave = useCallback(
    async (salonId: string) => {
      if (!userId) {
        dispatch({ type: 'openAuth', reason: 'save' });
        return;
      }
      const saving = !savedIds.includes(salonId);
      setSavedIds((ids) => (saving ? [salonId, ...ids] : ids.filter((id) => id !== salonId)));
      const ok = await setSaved(userId, salonId, saving);
      if (!ok) {
        setSavedIds((ids) => (saving ? ids.filter((id) => id !== salonId) : [salonId, ...ids]));
        flash(isArabic ? 'تعذّر الحفظ. حاول مرة أخرى.' : 'Could not save that. Try again.');
      }
    },
    [flash, isArabic, savedIds, userId],
  );

  const waitlistFailureText = useCallback(
    (failure: WaitlistFailure): string => {
      const messages: Record<WaitlistFailure, { en: string; ar: string }> = {
        notConfigured: {
          en: 'Not saved — no database is connected.',
          ar: 'لم يُحفظ — لا توجد قاعدة بيانات متصلة.',
        },
        notSignedIn: { en: 'Sign in first.', ar: 'سجّل الدخول أولاً.' },
        notOffered: {
          en: 'Nothing is being held for you.',
          ar: 'لا يوجد موعد محجوز لك.',
        },
        alreadyWaiting: {
          en: 'You’re already on the waitlist for that day.',
          ar: 'أنت بالفعل في قائمة الانتظار لذلك اليوم.',
        },
        noWaitlist: {
          en: 'This salon isn’t taking a waitlist.',
          ar: 'هذا الصالون لا يستقبل قائمة انتظار.',
        },
        badServices: {
          en: 'One of those services isn’t bookable here.',
          ar: 'إحدى الخدمات غير متاحة للحجز هنا.',
        },
        gone: {
          en: 'That seat has gone. You’re still on the list.',
          ar: 'ذهب هذا الموعد. ما زلت في القائمة.',
        },
        queueBehind: {
          en: 'Someone else is waiting for that slot, so it passes on.',
          ar: 'هناك شخص آخر ينتظر هذا الموعد، لذا ينتقل إليه.',
        },
        slotTaken: {
          en: 'That time was just taken.',
          ar: 'حُجز هذا الوقت للتو.',
        },
        network: {
          en: 'Could not save. Check your connection and try again.',
          ar: 'تعذّر الحفظ. تحقق من الاتصال وحاول مرة أخرى.',
        },
      };
      return isArabic ? messages[failure].ar : messages[failure].en;
    },
    [isArabic],
  );

  const refreshMyWaitlist = useCallback(async () => {
    if (!isSupabaseConfigured || !userId) return;
    setMyWaitlist(await loadMyWaitlist());
  }, [userId]);

  const refreshSalonWaitlist = useCallback(async () => {
    if (!ownedSalonId) return;
    setSalonWaitlist(await loadSalonWaitlist(ownedSalonId));
  }, [ownedSalonId]);

  // ---------------------------------------------------------------------------
  // Keeping screens current. There is no realtime channel, so what somebody
  // else did — a customer booking, the salon confirming, a new review — used to
  // appear only after a restart. Each of these re-reads while the app is in
  // front of the person and again the moment it comes back; a failed re-read
  // keeps what is already shown rather than blanking it.
  // ---------------------------------------------------------------------------
  const inCustomerMode = state.mode === 'customer';
  const inVendorMode = state.mode === 'vendor';

  const quietMyWaitlist = useCallback(async () => {
    if (!isSupabaseConfigured || !userId) return;
    const next = await loadMyWaitlist();
    if (next.source === 'live') setMyWaitlist(next);
  }, [userId]);
  const quietSalonWaitlist = useCallback(async () => {
    if (!ownedSalonId) return;
    const next = await loadSalonWaitlist(ownedSalonId);
    if (next.source === 'live') setSalonWaitlist(next);
  }, [ownedSalonId]);
  const quietVendorDay = useCallback(async () => {
    if (!ownedSalonId || vendorDayOffset == null) return;
    const next = await loadVendorDay(ownedSalonId, dateAtOffset(vendorDayOffset));
    if (next.source === 'live') setVendorDay(next);
  }, [ownedSalonId, vendorDayOffset]);
  const quietOwner = useCallback(async () => {
    if (!isSupabaseConfigured || !userId) return;
    const next = await loadMySalon(userId);
    if (next.status !== 'error') setOwner(next);
  }, [userId]);
  const quietVendorReviews = useCallback(async () => {
    if (!ownedSalonId) return;
    const next = await loadSalonReviews(ownedSalonId);
    if (next.source === 'live') setVendorReviews(next);
  }, [ownedSalonId]);

  useLiveRefresh(reloadCatalog, 90_000, isSupabaseConfigured && inCustomerMode);
  useLiveRefresh(refreshBookings, 30_000, inCustomerMode && Boolean(userId));
  useLiveRefresh(quietMyWaitlist, 30_000, inCustomerMode && Boolean(userId));
  useLiveRefresh(quietVendorDay, 30_000, inVendorMode && Boolean(ownedSalonId));
  useLiveRefresh(quietSalonWaitlist, 30_000, inVendorMode && Boolean(ownedSalonId));
  useLiveRefresh(quietOwner, 120_000, inVendorMode && Boolean(userId));
  useLiveRefresh(
    quietVendorReviews,
    60_000,
    inVendorMode && Boolean(ownedSalonId) && state.screen === 'v_reviews',
  );

  /** Puts the customer in the queue for a day, or a window within it. */
  const joinWaitlist = useCallback(
    async (request: WaitlistRequest) => {
      const failure = await joinWaitlistRow(request);
      if (failure) {
        flash(waitlistFailureText(failure));
        return;
      }
      dispatch({ type: 'closeWaitlistSheet' });
      await refreshMyWaitlist();

      // Permission is asked here and nowhere else. Joining a waitlist is the
      // one moment being notified is obviously the point, so it is the moment
      // most likely to be granted — and a refusal is close to permanent, since
      // the browser stops asking and only site settings can undo it. Never on
      // load.
      // 'on' as well as 'ask'. Permission already granted does not mean a
      // device is registered — a registration that failed once used to leave
      // the browser stuck saying yes with nothing on file — so going through
      // here on every join is what repairs it. It is one request when there is
      // nothing to do, and no prompt: the browser only asks once.
      const push = pushState();
      if (isPushConfigured && (push === 'ask' || push === 'on')) {
        const failure = await subscribeToPush();
        flash(failure ? t.waitlistPushRefused : t.waitlistPushGranted);
        return;
      }

      flash(isArabic ? 'أضفناك لقائمة الانتظار ✓' : 'You’re on the waitlist ✓');
    },
    [flash, isArabic, refreshMyWaitlist, t, waitlistFailureText],
  );

  // Reminders (0028): offered on the confirmation screen only when the
  // server is actually sending them, so the button never promises nothing.
  const [remindersOn, setRemindersOn] = useState(false);
  useEffect(() => {
    if (!userId) {
      setRemindersOn(false);
      return;
    }
    let cancelled = false;
    void remindersEnabled().then((on) => {
      if (!cancelled) setRemindersOn(on);
    });
    return () => {
      cancelled = true;
    };
  }, [userId]);

  const enableReminders = useCallback(async () => {
    const push = pushState();
    if (!isPushConfigured || (push !== 'ask' && push !== 'on')) {
      flash(t.remindRefused);
      return;
    }
    const failure = await subscribeToPush();
    flash(failure ? t.remindRefused : t.remindOn);
  }, [flash, t]);

  // The salon owner's way to be told about new bookings (0033). The customer
  // side asks for notification permission when joining a waitlist or after
  // booking — moments an owner never reaches — so without this row an owner's
  // phone was never registered and the alert had nowhere to go.
  const enableBookingAlerts = useCallback(async () => {
    const push = pushState();
    if (!isPushConfigured || (push !== 'ask' && push !== 'on')) {
      flash(t.alertsRefused);
      return;
    }
    const failure = await subscribeToPush();
    flash(failure ? t.alertsRefused : t.alertsOn);
  }, [flash, t]);

  const leaveWaitlist = useCallback(
    async (entryId: string) => {
      const failure = await leaveWaitlistRow(entryId);
      if (failure) {
        flash(waitlistFailureText(failure));
        return;
      }
      await refreshMyWaitlist();
      flash(isArabic ? 'تمت إزالتك من القائمة' : 'Removed from the waitlist');
    },
    [flash, isArabic, refreshMyWaitlist, waitlistFailureText],
  );

  /**
   * Takes the offered seat. This books it for real, through the same priced
   * path as any other appointment — a slot claimed off the waitlist is not a
   * lesser kind of booking.
   */
  const claimSeat = useCallback(
    async (offerId: string) => {
      const result = await claimOffer(offerId);
      if ('error' in result) {
        flash(waitlistFailureText(result.error));
        await refreshMyWaitlist();
        return;
      }
      setLastReference(result.reference);
      await Promise.all([refreshMyWaitlist(), refreshBookings()]);
      dispatch({ type: 'go', screen: 'bookings' });
      flash(isArabic ? 'تم حجز الموعد ✓' : 'The seat is yours ✓');
    },
    [flash, isArabic, refreshBookings, refreshMyWaitlist, waitlistFailureText],
  );

  /**
   * The seat a notification was about, claimed from the token in its link.
   *
   * Same outcome as tapping "Take this seat" on the Bookings screen, which is
   * the point: one tap from the notification instead of two, on a hold that
   * only lasts fifteen minutes.
   */
  const claimByToken = useCallback(
    async (token: string) => {
      const result = await claimOfferByToken(token);
      if ('error' in result) {
        // Whatever went wrong, the Bookings screen is where the answer is: the
        // seat is either still held, gone, or already theirs.
        dispatch({ type: 'go', screen: 'bookings' });
        flash(waitlistFailureText(result.error));
        await refreshMyWaitlist();
        return;
      }
      setLastReference(result.reference);
      await Promise.all([refreshMyWaitlist(), refreshBookings()]);
      dispatch({ type: 'go', screen: 'bookings' });
      flash(isArabic ? 'تم حجز الموعد ✓' : 'The seat is yours ✓');
    },
    [flash, isArabic, refreshBookings, refreshMyWaitlist, waitlistFailureText],
  );

  useEffect(() => {
    const token = pendingClaim.current;
    if (!token || session.status === 'loading') return;

    // A notification is a customer's, so a link should not land somebody on the
    // chooser wondering which half of the app they are in.
    if (state.mode === null) dispatch({ type: 'pickMode', mode: 'customer' });

    if (!userId) {
      // Keep the token: the sheet is in-app, so signing in lands back here with
      // this effect running again and the seat still held.
      if (!claimPrompted.current) {
        claimPrompted.current = true;
        dispatch({ type: 'openAuth', reason: 'booking' });
      }
      return;
    }

    pendingClaim.current = null;
    void claimByToken(token);
  }, [claimByToken, session.status, state.mode, userId]);

  const extendHold = useCallback(
    async (offerId: string) => {
      const failure = await extendOffer(offerId);
      if (failure) {
        flash(waitlistFailureText(failure));
      } else {
        flash(isArabic ? 'تم تمديد المهلة ✓' : 'Given longer ✓');
      }
      await refreshSalonWaitlist();
    },
    [flash, isArabic, refreshSalonWaitlist, waitlistFailureText],
  );

  /** The salon sending a lapsed offer round again, to whoever is next. */
  const reoffer = useCallback(
    async (entryId: string) => {
      const failure = await reofferSlot(entryId);
      if (failure) {
        flash(waitlistFailureText(failure));
      } else {
        flash(isArabic ? 'أُرسل الموعد للتالي في القائمة ✓' : 'Offered to the next in line ✓');
      }
      await refreshSalonWaitlist();
    },
    [flash, isArabic, refreshSalonWaitlist, waitlistFailureText],
  );

  const bookingFailureText = useCallback(
    (failure: BookingFailure): string => {
      switch (failure) {
        case 'slotTaken':
          return isArabic
            ? 'حُجز هذا الوقت للتو. اختر وقتاً آخر.'
            : 'That time was just taken. Please pick another.';
        case 'noServices':
          return isArabic ? 'اختر خدمة أولاً.' : 'Choose a service first.';
        case 'noSlot':
          return isArabic ? 'اختر وقتاً أولاً.' : 'Pick a time first.';
        case 'closed':
          return isArabic
            ? 'الصالون غير مفتوح في هذا الوقت. اختر وقتاً آخر.'
            : "The salon isn't open then. Please pick another time.";
        case 'sampleData':
          return isArabic
            ? 'هذه بيانات تجريبية ولا يمكن الحجز عليها.'
            : "That's sample data — it can't be booked.";
        default:
          return isArabic
            ? 'تعذّر حفظ الحجز. تحقّق من اتصالك وحاول مجدداً.'
            : "Couldn't save your booking. Check your connection and try again.";
      }
    },
    [isArabic],
  );

  const confirmBooking = useCallback(async () => {
    // The first thing in the app that is genuinely per-account: a booking has to
    // belong to somebody. This is the sign-in gate the auth work deferred until
    // there was real data behind it.
    if (isSupabaseConfigured && !userId) {
      dispatch({ type: 'openAuth', reason: 'booking' });
      return;
    }

    if (persistBookings) {
      const result = await createBooking(
        {
          salonId: salon.id,
          salonName: salon.name,
          salonNameAr: salon.ar,
          salonTile: salon.tile,
          // The "any professional" option is a UI affordance, not a staff row,
          // so it goes to the database as null.
          staffId: staffMember && staffMember.id !== 'any' ? staffMember.id : null,
          staffName: staffMember?.name ?? ANY_PROFESSIONAL.en,
          staffNameAr: staffMember?.arName ?? ANY_PROFESSIONAL.ar,
          services: selectedServices,
          date: dateAtOffset(state.dateIdx),
          time: slotSummary,
          paymentMethod: state.payId,
        },
        userId,
      );

      if ('error' in result) {
        flash(bookingFailureText(result.error));
        return;
      }
      setLastReference(result.reference);
      await refreshBookings();
      dispatch({ type: 'bookingConfirmed' });
      return;
    }

    // No backend configured: the prototype's in-memory behaviour, unchanged.
    const booking: Booking = {
      tile: salon.tile,
      salon: salon.name,
      salonAr: salon.ar,
      services: selectedServices.map((service) => service.name).join(' · ') || 'Appointment',
      servicesAr: selectedServices.map((service) => service.ar).join(' · ') || 'موعد',
      when: `${dayLabel(dateAtOffset(state.dateIdx), 'en')} · ${slotSummary}`,
      whenAr: `${dayLabel(dateAtOffset(state.dateIdx), 'ar')} · ${slotSummary}`,
      staff: staffMember?.name ?? ANY_PROFESSIONAL.en,
      staffAr: staffMember?.arName ?? ANY_PROFESSIONAL.ar,
      status: 'CONFIRMED',
    };
    setLocalBookings((current) => [booking, ...current]);
    setLastReference('');
    dispatch({ type: 'bookingConfirmed' });
  }, [
    bookingFailureText,
    flash,
    persistBookings,
    refreshBookings,
    salon,
    selectedServices,
    slotSummary,
    staffMember,
    state.dateIdx,
    state.payId,
    userId,
  ]);

  /** Moves the booking the customer tapped "Reschedule" on to the chosen slot. */
  const rescheduleBooking = useCallback(async () => {
    const target = [...upcomingBookings, ...pastBookings].find(
      (booking) => booking.id === state.rescheduleId,
    );
    if (!state.rescheduleId || !target) {
      // Nothing to move — most likely a demo booking with no database row.
      dispatch({ type: 'cancelRescheduling' });
      dispatch({ type: 'go', screen: 'bookings' });
      return;
    }

    // Keep the appointment's original length; only its start is changing.
    const durationMs =
      target.startsAt && target.endsAt
        ? new Date(target.endsAt).getTime() - new Date(target.startsAt).getTime()
        : 0;

    const result = await moveBooking(
      state.rescheduleId,
      dateAtOffset(state.dateIdx),
      slotSummary,
      durationMs,
    );
    if ('error' in result) {
      flash(bookingFailureText(result.error));
      return;
    }
    await refreshBookings();
    dispatch({ type: 'cancelRescheduling' });
    dispatch({ type: 'go', screen: 'bookings' });
    flash(isArabic ? 'تم نقل موعدك ✓' : 'Your appointment has been moved ✓');
  }, [
    bookingFailureText,
    flash,
    isArabic,
    pastBookings,
    refreshBookings,
    slotSummary,
    state.dateIdx,
    state.rescheduleId,
    upcomingBookings,
  ]);

  const cancelBooking = useCallback(
    async (bookingId: string) => {
      const result = await cancelBookingRow(bookingId);
      dispatch({ type: 'dismissCancel' });
      if ('error' in result) {
        flash(bookingFailureText(result.error));
        return;
      }
      await refreshBookings();
      flash(isArabic ? 'تم إلغاء الموعد' : 'Appointment cancelled');
    },
    [bookingFailureText, flash, isArabic, refreshBookings],
  );

  // A salon's reviews, read when its Reviews screen is open. Remote state, so
  // it lives here like availability does; the sample catalogue keeps its
  // sample reviews, because its salons are not rows anybody could review.
  const [publicReviews, setPublicReviews] = useState<PublicReviews>({ source: 'loading', reviews: [] });
  useEffect(() => {
    if (state.screen !== 'reviews') return;
    if (!isSupabaseConfigured || catalogSource !== 'live') {
      setPublicReviews({ source: 'demo', reviews: [] });
      return;
    }
    let cancelled = false;
    setPublicReviews({ source: 'loading', reviews: [] });
    void loadPublicReviews(salon.id).then((result) => {
      if (!cancelled) setPublicReviews(result);
    });
    return () => {
      cancelled = true;
    };
  }, [catalogSource, salon.id, state.screen]);

  // The score beside the salon's name came from the catalogue read when the
  // app opened, so it lagged behind the reviews themselves — "New" on the salon
  // page while the Reviews screen listed stars. Whenever the reviews are read,
  // the salon's score and count follow them. public_reviews() returns the
  // published ones, which is what salon_ratings averages too.
  useEffect(() => {
    if (publicReviews.source !== 'live') return;
    const list = publicReviews.reviews;
    const count = list.length;
    const average = count
      ? Math.round((list.reduce((sum, review) => sum + review.rating, 0) / count) * 10) / 10
      : null;
    setCatalog((previous) => {
      const current = previous.salons.find((s) => s.id === salon.id);
      if (!current || (current.rating === average && current.reviews === count)) return previous;
      return {
        ...previous,
        salons: previous.salons.map((s) =>
          s.id === salon.id ? { ...s, rating: average, reviews: count } : s,
        ),
      };
    });
  }, [publicReviews, salon.id]);

  const submitReview = useCallback(
    async (booking: Booking, rating: number, body: string): Promise<boolean> => {
      if (!booking.id || !booking.salonId) return false;
      const failure = await writeReview({
        bookingId: booking.id,
        salonId: booking.salonId,
        customerId: userId,
        rating,
        body,
      });
      if (failure) {
        const messages: Record<ReviewFailure, { en: string; ar: string }> = {
          notConfigured: { en: 'Not saved — no database is connected.', ar: 'لم يُحفظ — لا توجد قاعدة بيانات متصلة.' },
          notSignedIn: { en: 'Sign in to write a review.', ar: 'سجّل الدخول لكتابة تقييم.' },
          notCompleted: {
            en: 'You can review this visit once the salon marks it complete.',
            ar: 'يمكنك تقييم هذه الزيارة بعد أن يؤكد الصالون اكتمالها.',
          },
          already: { en: 'You have already reviewed this visit.', ar: 'لقد قيّمت هذه الزيارة من قبل.' },
          network: {
            en: 'Could not post your review. Check your connection and try again.',
            ar: 'تعذّر نشر تقييمك. تحقق من الاتصال وحاول مرة أخرى.',
          },
        };
        const message = messages[failure];
        flash(isArabic ? message.ar : message.en);
        if (failure === 'already') {
          dispatch({ type: 'closeReview' });
          await refreshBookings();
        }
        return false;
      }
      dispatch({ type: 'closeReview' });
      await refreshBookings();
      // The new review counts in the salon's score straight away.
      void reloadCatalog();
      flash(isArabic ? 'شكرًا — نُشر تقييمك' : 'Thank you — your review is posted');
      return true;
    },
    [flash, isArabic, refreshBookings, reloadCatalog, userId],
  );

  const openConversation = useCallback(
    (target: 'bot' | 'inbox') => {
      dispatch({ type: 'openConversation', target, from: state.screen as CustomerScreen });
    },
    [state.screen],
  );

  const value = useMemo<AppContextValue>(
    () => ({
      state,
      dispatch,
      t,
      isArabic,
      dir: isArabic ? 'rtl' : 'ltr',
      backIcon: isArabic ? '→' : '←',
      arrow: isArabic ? '←' : '→',
      chevron: isArabic ? '‹' : '›',
      money,
      catalogSource,
      catalogError,
      salons: catalog.salons,
      salonServices,
      salonStaff,
      salonPhotos,
      salon,
      selectedServices,
      totals,
      staffName,
      dateSummary,
      slotSummary,
      availability,
      othersFree,
      pickSlotWithAnyone,
      owner,
      modePending,
      vendorDay,
      timeBlocks,
      blockTime,
      addWalkIn,
      unblockTime,
      photos,
      photoBusy,
      addPhoto,
      removePhoto,
      setCoverPhoto,
      describePhoto,
      vendorReviews,
      commission,
      admin,
      adminVerify,
      adminPublish,
      adminReject,
      adminClose,
      adminSetRate,
      myWaitlist,
      salonWaitlist,
      leaveWaitlist,
      claimSeat,
      extendHold,
      reoffer,
      setAppointment,
      reassignTo,
      answerReview,
      saveMyName,
      setSlotStep,
      setWaitlistEnabled,
      setDayHours,
      registerSalon,
      saveBusinessProfile,
      saveService,
      removeService,
      toggleServiceLive,
      saveStaff,
      removeStaff,
      session,
      requestPasscode,
      submitPasscode,
      signOut,
      deleteAccount,
      closeMySalon,
      upcomingBookings,
      pastBookings,
      bookingsPersisted: persistBookings,
      bookingsLoading,
      lastReference,
      rescheduleBooking,
      cancelBooking,
      publicReviews,
      submitReview,
      flash,
      sendBot,
      pickBotTopic,
      runBotAction,
      inbox,
      thread,
      unreadMessages,
      savedIds,
      toggleSave,
      remindersOn,
      enableReminders,
      enableBookingAlerts,
      openSalonChat,
      openInboxThread,
      sendThreadMessage,
      joinWaitlist,
      confirmBooking,
      openConversation,
    }),
    [
      catalog.salons,
      catalogError,
      catalogSource,
      confirmBooking,
      dateSummary,
      flash,
      isArabic,
      joinWaitlist,
      money,
      openConversation,
      pickBotTopic,
      runBotAction,
      inbox,
      thread,
      unreadMessages,
      savedIds,
      toggleSave,
      remindersOn,
      enableReminders,
      enableBookingAlerts,
      openSalonChat,
      openInboxThread,
      sendThreadMessage,
      requestPasscode,
      salon,
      salonServices,
      salonStaff,
      salonPhotos,
      selectedServices,
      sendBot,
      session,
      signOut,
      deleteAccount,
      closeMySalon,
      slotSummary,
      availability,
      othersFree,
      pickSlotWithAnyone,
      owner,
      modePending,
      vendorDay,
      timeBlocks,
      blockTime,
      addWalkIn,
      unblockTime,
      photos,
      photoBusy,
      addPhoto,
      removePhoto,
      setCoverPhoto,
      describePhoto,
      vendorReviews,
      commission,
      admin,
      adminVerify,
      adminPublish,
      adminReject,
      adminClose,
      adminSetRate,
      myWaitlist,
      salonWaitlist,
      leaveWaitlist,
      claimSeat,
      extendHold,
      reoffer,
      setAppointment,
      reassignTo,
      answerReview,
      saveMyName,
      setSlotStep,
      setWaitlistEnabled,
      setDayHours,
      registerSalon,
      saveBusinessProfile,
      saveService,
      removeService,
      toggleServiceLive,
      saveStaff,
      removeStaff,
      submitPasscode,
      upcomingBookings,
      pastBookings,
      persistBookings,
      bookingsLoading,
      lastReference,
      rescheduleBooking,
      cancelBooking,
      publicReviews,
      submitReview,
      staffName,
      state,
      t,
      totals,
    ],
  );

  return <AppContext.Provider value={value}>{children}</AppContext.Provider>;
}
