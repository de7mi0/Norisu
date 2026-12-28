import type {
  CustomerScreen,
  Lang,
  LegalTab,
  Mode,
  Screen,
  VendorScreen,
  VendorService,
  VendorStaff,
} from '../types';
import { MAX_FIELD_LENGTH } from './replies';
import { GREETING, type AssistantMessage } from './assistant';
import { MESSAGE_MAX_LENGTH } from '../data/conversations';
import {
  defaultChannel,
  normalizeCode,
  NAME_MAX_LENGTH,
  type AuthChannel,
  type AuthFailure,
} from '../lib/auth';
import { REASON_MAX_LENGTH } from '../data/admin';
import { tile } from '../theme';

export interface ServiceForm {
  name: string;
  price: string;
  dur: string;
}

/**
 * The sign-in sheet's own state. The session itself is not here — it lives with
 * Supabase and is read through `useSession` — this is only what the two steps
 * of the form need to draw themselves.
 */
export interface AuthForm {
  channel: AuthChannel;
  /** What the customer typed: a mobile number or an e-mail address. */
  identifier: string;
  code: string;
  step: 'identifier' | 'code';
  /** A request is in flight; the buttons are disabled while it is. */
  pending: boolean;
  error: AuthFailure | null;
  /** When the last passcode went out, so the screen can time the resend. */
  sentAt: number;
}

const emptyAuthForm: AuthForm = {
  channel: defaultChannel,
  identifier: '',
  code: '',
  step: 'identifier',
  pending: false,
  error: null,
  sentAt: 0,
};

/** An identifier is longer than a service name but still worth capping. */
const MAX_IDENTIFIER_LENGTH = 80;

export interface StaffForm {
  name: string;
  role: string;
}

export interface AppState {
  /** `null` until the visitor picks customer or vendor on the chooser screen. */
  mode: Mode | null;
  screen: Screen;
  lang: Lang;

  salonId: string;
  /** Service ids the customer has added to the current booking. */
  selected: Record<string, boolean>;
  staffId: string | null;
  dateIdx: number;
  /**
   * The chosen time as the customer reads it, "14:30". Held as the time
   * itself rather than a position in a list, because the list of offered times
   * now changes with the day, the staff member and the services chosen — an
   * index into it would quietly come to mean a different time.
   */
  slotTime: string | null;
  payId: string;
  activeCat: string;
  /**
   * What the customer has typed into the search field on Explore.
   *
   * UI state, so it belongs in the reducer: the catalogue it filters is
   * already loaded, and nothing is asked of the database (see `lib/search.ts`).
   * A non-empty query takes over the screen — the featured salon, the headline
   * and the category rail step aside — because searching within a category
   * silently returns nothing and reads as a fault.
   */
  query: string;
  /**
   * The city Explore is showing, as its English id from `data/cities.ts`, or
   * null for the whole Kingdom. Remembered on this device (see AppContext),
   * because somebody in Jeddah should not have to choose Jeddah every visit.
   */
  city: string | null;
  /** True while the city chooser is open over Explore. */
  citySheet: boolean;
  /** The past booking the customer is writing a review of, if any. */
  reviewBookingId: string | null;
  bookTab: 'upcoming' | 'past';
  /** True while the time picker is moving an existing booking. */
  reschedule: boolean;
  /**
   * Which booking is being moved. Without this the flow could only ever create
   * a new appointment, which is exactly the bug: the old one stayed booked.
   */
  rescheduleId: string | null;
  /** Booking awaiting a "yes, really" before it is cancelled. */
  cancelingId: string | null;

  /** Screen to return to when leaving chat or the assistant. */
  retScreen: CustomerScreen;
  /** Screen to return to when leaving the customer's list of conversations. */
  inboxRet: CustomerScreen;
  /** Screen to return to when leaving vendor onboarding. */
  obBack: 'chooser' | 'v_more';

  /**
   * The conversation on screen, in whichever mode. `conversationId` is null
   * for one not yet started — a customer who tapped "Message the salon" and
   * has not sent anything — and the first message creates it. `salonId` null
   * means Saloni support. The messages themselves are remote state and live
   * in AppContext; only what identifies the thread lives here.
   */
  thread: {
    conversationId: string | null;
    salonId: string | null;
    name: string;
    nameAr: string;
    canReply: boolean;
  } | null;
  threadInput: string;
  threadSending: boolean;
  botMsgs: AssistantMessage[];
  botInput: string;
  /** The last thing typed to the assistant, offered as the first message to a person. */
  botQuestion: string;

  /**
   * The waitlist sheet: null when shut, and otherwise carrying the time the
   * customer tapped so it knows what window to suggest — `time: null` means
   * they came from the fully-booked card and will take anything that day. The
   * entries themselves are remote state and live in AppContext.
   */
  waitlistSheet: { time: string | null } | null;
  /**
   * The owner's "block this time out" sheet. Only the form lives here; the
   * blocks themselves are remote state and live in AppContext, same split as
   * the waitlist.
   */
  blockSheet: {
    /** '' means the whole salon rather than one person. */
    staffId: string;
    from: string;
    to: string;
    reason: string;
    saving: boolean;
  } | null;
  /**
   * The salon writing a booking of its own: a walk-in at the counter or a
   * caller on the phone. UI state only — what it produces is a row, and the
   * row is remote state on `vendorDay` like every other appointment.
   */
  walkInSheet: {
    name: string;
    phone: string;
    /** '' means "whoever is free", the same as a customer's "any professional". */
    staffId: string;
    /** "14:30", in the salon's own time. */
    at: string;
    /** Service ids, in the order they were tapped. */
    serviceIds: string[];
    saving: boolean;
  } | null;
  /** Hides the offered-seat banner without giving the seat up. */
  seatBannerDismissed: boolean;

  /**
   * The "delete my account" sheet. Two steps on purpose: the second asks the
   * person to type the word, because this cannot be undone and a mis-tap on a
   * phone is how it would otherwise happen.
   */
  deleteSheet: { typed: string; saving: boolean } | null;

  /**
   * The "close this salon" sheet. Two steps for the reason deleteSheet has
   * two: it cannot be undone from inside the app, and a mis-tap on a phone is
   * otherwise all it takes to shut a business.
   */
  closeSheet: { typed: string; saving: boolean } | null;

  /** The "your name" sheet. UI state only — the value itself lives on the profile. */
  nameModal: boolean;
  nameForm: string;

  /** Which half of the privacy-and-terms page is showing. */
  legalTab: LegalTab;

  /**
   * Saloni's back office. `adminSalonId` is which salon is open on the detail
   * screen; the register itself is remote state in AppContext, like every
   * other thing the database owns.
   */
  adminSalonId: string | null;
  /**
   * The sheet that asks why, shared by denying and closing because both need
   * the same thing and neither may happen without it. `kind` says which verb
   * is being confirmed.
   */
  adminReasonSheet: { kind: 'reject' | 'close'; text: string; saving: boolean } | null;
  /** The commission field while it is being edited, as typed. */
  adminRateForm: string | null;

  /**
   * Which appointment the owner has open on the calendar, by id, and null when
   * the sheet is closed. Only the *choice* lives here; the appointment itself
   * is remote state on `vendorDay`.
   */
  apptSheet: string | null;

  vDay: number;
  /** Vendor services switched off (hidden from customers), keyed by service id. */
  vOff: Record<string, boolean>;
  extraServices: VendorService[];
  extraStaff: VendorStaff[];
  svcModal: boolean;
  svcForm: ServiceForm;
  staffModal: boolean;
  staffForm: StaffForm;

  /** The sign-in sheet, which floats over whichever screen is showing. */
  authOpen: boolean;
  /**
   * Why the sheet opened. 'booking' means the customer was interrupted at
   * checkout and needs telling why, rather than being shown a bare form.
   */
  authReason: 'booking' | 'vendor' | 'message' | 'save' | null;
  authForm: AuthForm;

  toast: string;
}

export const initialState: AppState = {
  mode: null,
  screen: 'home',
  lang: 'en',

  salonId: 'maison',
  selected: {},
  staffId: null,
  dateIdx: 1,
  slotTime: null,
  payId: 'cash',
  activeCat: 'All',
  query: '',
  city: null,
  citySheet: false,
  reviewBookingId: null,
  bookTab: 'upcoming',
  reschedule: false,
  rescheduleId: null,
  cancelingId: null,

  retScreen: 'home',
  obBack: 'chooser',

  inboxRet: 'profile',
  thread: null,
  threadInput: '',
  threadSending: false,
  botMsgs: [GREETING],
  botInput: '',
  botQuestion: '',

  waitlistSheet: null,
  blockSheet: null,
  walkInSheet: null,
  deleteSheet: null,
  seatBannerDismissed: false,

  // Today. The strip used to be four fixed dates in July 2026, where 3 was the
  // last of them; it is now the week from today, so the owner opens on today.
  vDay: 0,
  vOff: {},
  extraServices: [],
  extraStaff: [],
  closeSheet: null,
  nameModal: false,
  nameForm: '',
  legalTab: 'privacy',
  adminSalonId: null,
  adminReasonSheet: null,
  adminRateForm: null,
  apptSheet: null,
  svcModal: false,
  svcForm: { name: '', price: '', dur: '' },
  staffModal: false,
  staffForm: { name: '', role: '' },

  authOpen: false,
  authReason: null,
  authForm: emptyAuthForm,

  toast: '',
};

/**
 * The privacy-and-terms page asked for by name in the address bar.
 *
 * Both app stores want a URL a reviewer can open cold — no account, no tapping
 * through an app they have not seen before — and the Saudi PDPL wants one
 * whether the stores ask or not. `?legal` is that URL, and it is read *before*
 * the first render rather than in an effect afterwards, so the page opens on
 * the policy instead of flashing the chooser on the way to it.
 *
 * An unrecognised value still lands on the privacy half: somebody who typed
 * the address slightly wrong wanted the policy, not the front door.
 */
function legalTabFromSearch(search: string): LegalTab | null {
  const value = new URLSearchParams(search).get('legal');
  if (value === null) return null;
  const tab = value.toLowerCase();
  // `?legal=delete` is the account-deletion page Google Play asks for.
  return tab === 'terms' || tab === 'cookies' || tab === 'delete' ? tab : 'privacy';
}

/** Initial state, with `?legal` honoured before anything has rendered. */
export function initialStateFor(search: string): AppState {
  const tab = legalTabFromSearch(search);
  if (!tab) return initialState;
  // Customer mode, because the chooser is not somewhere a reviewer following a
  // policy link should have to make a decision.
  return { ...initialState, mode: 'customer', screen: 'legal', legalTab: tab };
}

/**
 * Where the back arrow leads from each screen.
 *
 * Values widened from `CustomerScreen` to `Screen` when the back office
 * arrived: its detail screen returns to its own register, not to the
 * customer's home.
 */
const BACK_MAP: Partial<Record<Screen, Screen>> = {
  salon: 'home',
  staff: 'salon',
  time: 'staff',
  pay: 'time',
  reviews: 'salon',
  legal: 'profile',
  saved: 'profile',
  a_salon: 'a_queue',
  a_inbox: 'a_queue',
  a_thread: 'a_inbox',
  v_inbox: 'v_more',
  v_thread: 'v_inbox',
};

export type Action =
  | { type: 'setLang'; lang: Lang }
  | { type: 'pickMode'; mode: Mode; ownsSalon?: boolean }
  | { type: 'goStart' }
  | { type: 'openAdminSalon'; salonId: string }
  | { type: 'openAdminReason'; kind: 'reject' | 'close' }
  | { type: 'setAdminReason'; value: string }
  | { type: 'setAdminSaving'; saving: boolean }
  | { type: 'closeAdminReason' }
  | { type: 'setAdminRateForm'; value: string | null }
  | { type: 'go'; screen: Screen }
  | { type: 'back' }
  | { type: 'openSalon'; salonId: string }
  | { type: 'setCategory'; category: string }
  | { type: 'setQuery'; value: string }
  | { type: 'setCity'; city: string | null }
  | { type: 'openCitySheet' }
  | { type: 'closeCitySheet' }
  | { type: 'openReview'; bookingId: string }
  | { type: 'closeReview' }
  | { type: 'toggleService'; serviceId: string }
  | { type: 'pickStaff'; staffId: string }
  | { type: 'pickDate'; dateIdx: number }
  | { type: 'pickSlot'; time: string }
  | { type: 'clearSlot' }
  | { type: 'pickPayment'; payId: string }
  | { type: 'bookingConfirmed' }
  | { type: 'setBookTab'; tab: 'upcoming' | 'past' }
  | { type: 'startReschedule'; salonId: string; bookingId: string }
  | { type: 'cancelRescheduling' }
  | { type: 'askCancel'; bookingId: string }
  | { type: 'dismissCancel' }
  | { type: 'openConversation'; target: 'chat' | 'bot' | 'inbox'; from: CustomerScreen }
  | {
      type: 'openThread';
      thread: NonNullable<AppState['thread']>;
      /** Where the thread screen is in this mode. */
      screen: 'chat' | 'v_thread' | 'a_thread';
      /** Customer mode only: where back goes. */
      from?: CustomerScreen;
      /** Something to start the message with, such as the question asked of the assistant. */
      draft?: string;
    }
  | { type: 'threadStarted'; conversationId: string }
  | { type: 'setThreadInput'; value: string }
  | { type: 'setThreadSending'; sending: boolean }
  | { type: 'threadSent' }
  | { type: 'setBotInput'; value: string }
  | { type: 'pushBot'; message: AssistantMessage }
  | { type: 'sendBot' }
  | { type: 'openWaitlistSheet'; time: string | null }
  | { type: 'closeWaitlistSheet' }
  | { type: 'dismissSeatBanner' }
  | { type: 'openAppointment'; bookingId: string }
  | { type: 'closeAppointment' }
  | { type: 'openLegal'; tab: LegalTab }
  | { type: 'setLegalTab'; tab: LegalTab }
  | { type: 'openNameSheet'; current: string }
  | { type: 'setNameForm'; value: string }
  | { type: 'closeNameSheet' }
  | { type: 'pickVendorDay'; index: number }
  | { type: 'toggleVendorService'; serviceId: string }
  | { type: 'openServiceModal' }
  | { type: 'closeServiceModal' }
  | { type: 'setServiceForm'; field: keyof ServiceForm; value: string }
  | { type: 'saveService' }
  | { type: 'openStaffModal' }
  | { type: 'closeStaffModal' }
  | { type: 'setStaffForm'; field: keyof StaffForm; value: string }
  | { type: 'saveStaff' }
  | { type: 'goOnboarding'; from: 'chooser' | 'v_more' }
  | { type: 'openBlockSheet'; from: string; to: string }
  | { type: 'setBlockField'; field: 'staffId' | 'from' | 'to' | 'reason'; value: string }
  | { type: 'setBlockSaving'; saving: boolean }
  | { type: 'closeBlockSheet' }
  | { type: 'openWalkInSheet'; at: string }
  | { type: 'setWalkInField'; field: 'name' | 'phone' | 'staffId' | 'at'; value: string }
  | { type: 'toggleWalkInService'; serviceId: string }
  | { type: 'setWalkInSaving'; saving: boolean }
  | { type: 'closeWalkInSheet' }
  | { type: 'openCloseSheet' }
  | { type: 'setCloseTyped'; value: string }
  | { type: 'setCloseSaving'; saving: boolean }
  | { type: 'closeCloseSheet' }
  | { type: 'openDeleteSheet' }
  | { type: 'setDeleteTyped'; value: string }
  | { type: 'setDeleteSaving'; saving: boolean }
  | { type: 'closeDeleteSheet' }
  | { type: 'openAuth'; reason?: 'booking' | 'vendor' | 'message' | 'save' }
  | { type: 'closeAuth' }
  | { type: 'setAuthChannel'; channel: AuthChannel }
  | { type: 'setAuthIdentifier'; value: string }
  | { type: 'setAuthCode'; value: string }
  | { type: 'authPending' }
  | { type: 'authCodeSent'; identifier: string; at: number }
  | { type: 'authFailed'; failure: AuthFailure }
  | { type: 'authEditIdentifier' }
  | { type: 'authSucceeded' }
  | { type: 'setToast'; message: string };

function clamp(value: string, max: number): string {
  return value.length > max ? value.slice(0, max) : value;
}

/** Derives up to two initials from a person's name, e.g. "Sara Malik" → "SM". */
function initialsFrom(name: string): string {
  const derived = name
    .split(/\s+/)
    .map((word) => word[0] ?? '')
    .join('')
    .slice(0, 2)
    .toUpperCase();
  return derived || 'NM';
}

function assertNever(action: never): never {
  throw new Error(`Unhandled action: ${JSON.stringify(action)}`);
}

export function appReducer(state: AppState, action: Action): AppState {
  switch (action.type) {
    case 'setLang':
      return { ...state, lang: action.lang };

    // Back to the opening screen, where customer, salon owner and admin are
    // chosen. The way out of every side used to lead straight into the other
    // one — the customer's into the salon portal — so leaving felt like
    // landing somewhere you never asked to go.
    case 'goStart':
      return { ...state, mode: null, screen: 'home' };

    case 'pickMode':
      if (action.mode === 'customer') return { ...state, mode: 'customer', screen: 'home' };
      // The back office opens on the register, because the first thing anybody
      // coming here wants is the list of salons waiting on a decision.
      if (action.mode === 'admin') {
        return { ...state, mode: 'admin', screen: 'a_queue', adminSalonId: null };
      }
      // An owner who already has a salon goes to their day. Registration is
      // for the first visit only; afterwards it is "Business profile" on More.
      if (action.ownsSalon) return { ...state, mode: 'vendor', screen: 'v_dash', obBack: 'chooser' };
      return { ...state, mode: 'vendor', screen: 'v_onboard', obBack: 'chooser' };

    case 'openAdminSalon':
      return {
        ...state,
        screen: 'a_salon',
        adminSalonId: action.salonId,
        // Anything half-typed about the previous salon goes with it. Carrying
        // a reason from one salon to the next is how the wrong one gets shut.
        adminReasonSheet: null,
        adminRateForm: null,
      };

    case 'openAdminReason':
      return { ...state, adminReasonSheet: { kind: action.kind, text: '', saving: false } };

    case 'setAdminReason':
      return state.adminReasonSheet
        ? {
            ...state,
            adminReasonSheet: {
              ...state.adminReasonSheet,
              text: clamp(action.value, REASON_MAX_LENGTH),
            },
          }
        : state;

    case 'setAdminSaving':
      return state.adminReasonSheet
        ? { ...state, adminReasonSheet: { ...state.adminReasonSheet, saving: action.saving } }
        : state;

    case 'closeAdminReason':
      return { ...state, adminReasonSheet: null };

    case 'setAdminRateForm':
      return { ...state, adminRateForm: action.value === null ? null : clamp(action.value, 6) };

    case 'go':
      return { ...state, screen: action.screen };

    case 'back': {
      const { screen, reschedule, retScreen } = state;
      // Abandoning a reschedule returns to the bookings list, not the flow.
      if (screen === 'time' && reschedule) {
        return { ...state, screen: 'bookings', reschedule: false, rescheduleId: null };
      }
      if (screen === 'chat' || screen === 'bot') {
        return { ...state, screen: retScreen || 'home' };
      }
      if (screen === 'inbox') {
        return { ...state, screen: state.inboxRet || 'profile' };
      }
      return { ...state, screen: BACK_MAP[screen] ?? 'home' };
    }

    case 'openSalon':
      return {
        ...state,
        salonId: action.salonId,
        screen: 'salon',
        selected: {},
        staffId: null,
        slotTime: null,
        reschedule: false,
        rescheduleId: null,
      };

    case 'setCategory':
      // Deliberately does NOT clear the query. It cannot need to: the category
      // rail is the only thing that dispatches this, and it is hidden while a
      // search is running, so the two filters can never both be set. Clearing
      // here would be a line that never runs, defending an invariant that is
      // actually held by the screen.
      return { ...state, activeCat: action.category };

    case 'setQuery':
      return { ...state, query: clamp(action.value, SEARCH_MAX_LENGTH) };

    case 'setCity':
      return { ...state, city: action.city, citySheet: false };

    case 'openCitySheet':
      return { ...state, citySheet: true };

    case 'closeCitySheet':
      return { ...state, citySheet: false };

    case 'openReview':
      return { ...state, reviewBookingId: action.bookingId };

    case 'closeReview':
      return { ...state, reviewBookingId: null };

    case 'toggleService':
      return {
        ...state,
        selected: { ...state.selected, [action.serviceId]: !state.selected[action.serviceId] },
      };

    case 'pickStaff':
      return { ...state, staffId: action.staffId };

    case 'pickDate':
      return { ...state, dateIdx: action.dateIdx };

    case 'pickSlot':
      return { ...state, slotTime: action.time };

    // The offered times reloaded and no longer include what was chosen, so the
    // selection is dropped rather than carried unbookable into checkout.
    case 'clearSlot':
      return state.slotTime == null ? state : { ...state, slotTime: null };

    case 'pickPayment':
      return { ...state, payId: action.payId };

    case 'bookingConfirmed':
      // The booking itself lives with Supabase, not here — this only moves the
      // customer on and clears the waitlist state the booking resolves.
      return {
        ...state,
        screen: 'confirm',
        reschedule: false,
        rescheduleId: null,
        seatBannerDismissed: false,
      };

    case 'setBookTab':
      return { ...state, bookTab: action.tab };

    case 'startReschedule':
      return {
        ...state,
        salonId: action.salonId,
        screen: 'time',
        reschedule: true,
        rescheduleId: action.bookingId,
        slotTime: null,
        cancelingId: null,
      };

    case 'cancelRescheduling':
      return { ...state, reschedule: false, rescheduleId: null };

    case 'askCancel':
      return { ...state, cancelingId: action.bookingId };

    case 'dismissCancel':
      return { ...state, cancelingId: null };

    case 'openConversation':
      // The list of conversations remembers its own way back, because a
      // thread opened from it overwrites retScreen with 'inbox'.
      return action.target === 'inbox'
        ? { ...state, inboxRet: action.from, screen: 'inbox' }
        : { ...state, retScreen: action.from, screen: action.target };

    case 'openThread': {
      const sameThread =
        state.thread?.conversationId != null &&
        state.thread.conversationId === action.thread.conversationId;
      return {
        ...state,
        thread: action.thread,
        screen: action.screen,
        retScreen: action.from ?? state.retScreen,
        // A half-written reply belongs to the thread it was written in.
        threadInput: action.draft
          ? clamp(action.draft, MESSAGE_MAX_LENGTH)
          : sameThread
            ? state.threadInput
            : '',
        threadSending: false,
      };
    }

    case 'threadStarted':
      return state.thread
        ? { ...state, thread: { ...state.thread, conversationId: action.conversationId } }
        : state;

    case 'setThreadInput':
      return { ...state, threadInput: clamp(action.value, MESSAGE_MAX_LENGTH) };

    case 'setThreadSending':
      // A failure only clears the flag: the words stay, so nothing typed is lost.
      return { ...state, threadSending: action.sending };

    case 'threadSent':
      return { ...state, threadSending: false, threadInput: '' };

    case 'setBotInput':
      return { ...state, botInput: clamp(action.value, MESSAGE_MAX_LENGTH) };

    case 'pushBot':
      return { ...state, botMsgs: [...state.botMsgs, action.message] };

    case 'sendBot': {
      const text = state.botInput.trim();
      if (!text) return state;
      return {
        ...state,
        botMsgs: [...state.botMsgs, { who: 'me', text }],
        botInput: '',
        botQuestion: text,
      };
    }

    case 'openWaitlistSheet':
      return { ...state, waitlistSheet: { time: action.time } };

    case 'closeWaitlistSheet':
      return { ...state, waitlistSheet: null };

    case 'openBlockSheet':
      // Opens on the next hour, running an hour. The overwhelmingly common
      // case is "I am running late, stop offering the rest of this morning",
      // and a sheet that opens on something sensible is one less thing to set.
      return {
        ...state,
        blockSheet: {
          staffId: '',
          from: action.from,
          to: action.to,
          reason: '',
          saving: false,
        },
      };

    case 'setBlockField':
      return state.blockSheet
        ? { ...state, blockSheet: { ...state.blockSheet, [action.field]: action.value } }
        : state;

    case 'setBlockSaving':
      return state.blockSheet
        ? { ...state, blockSheet: { ...state.blockSheet, saving: action.saving } }
        : state;

    case 'closeBlockSheet':
      return { ...state, blockSheet: null };

    case 'openWalkInSheet':
      // Opens on now, rounded, because the walk-in most worth recording is the
      // one already in the chair. Nobody is chosen and nothing is ticked: the
      // owner knows who and what, and guessing either would be a guess they
      // have to undo.
      return {
        ...state,
        walkInSheet: {
          name: '',
          phone: '',
          staffId: '',
          at: action.at,
          serviceIds: [],
          saving: false,
        },
      };

    case 'setWalkInField':
      return state.walkInSheet
        ? { ...state, walkInSheet: { ...state.walkInSheet, [action.field]: action.value } }
        : state;

    case 'toggleWalkInService':
      return state.walkInSheet
        ? {
            ...state,
            walkInSheet: {
              ...state.walkInSheet,
              serviceIds: state.walkInSheet.serviceIds.includes(action.serviceId)
                ? state.walkInSheet.serviceIds.filter((id) => id !== action.serviceId)
                : [...state.walkInSheet.serviceIds, action.serviceId],
            },
          }
        : state;

    case 'setWalkInSaving':
      return state.walkInSheet
        ? { ...state, walkInSheet: { ...state.walkInSheet, saving: action.saving } }
        : state;

    case 'closeWalkInSheet':
      return { ...state, walkInSheet: null };

    case 'openCloseSheet':
      return { ...state, closeSheet: { typed: '', saving: false } };

    case 'setCloseTyped':
      return state.closeSheet
        ? { ...state, closeSheet: { ...state.closeSheet, typed: clamp(action.value, 20) } }
        : state;

    case 'setCloseSaving':
      return state.closeSheet
        ? { ...state, closeSheet: { ...state.closeSheet, saving: action.saving } }
        : state;

    case 'closeCloseSheet':
      return { ...state, closeSheet: null };

    case 'openDeleteSheet':
      return { ...state, deleteSheet: { typed: '', saving: false } };

    case 'setDeleteTyped':
      return state.deleteSheet
        ? { ...state, deleteSheet: { ...state.deleteSheet, typed: clamp(action.value, 20) } }
        : state;

    case 'setDeleteSaving':
      return state.deleteSheet
        ? { ...state, deleteSheet: { ...state.deleteSheet, saving: action.saving } }
        : state;

    case 'closeDeleteSheet':
      return { ...state, deleteSheet: null };

    case 'dismissSeatBanner':
      return { ...state, seatBannerDismissed: true };

    case 'openAppointment':
      return { ...state, apptSheet: action.bookingId };
    case 'closeAppointment':
      return { ...state, apptSheet: null };
    case 'openLegal':
      // The policy is a customer-side screen; opened from the salon side or
      // the back office (the sign-in sheet floats over all three), it switches
      // over rather than landing on a screen that mode does not have.
      return { ...state, mode: 'customer', screen: 'legal', legalTab: action.tab };
    case 'setLegalTab':
      return { ...state, legalTab: action.tab };
    case 'openNameSheet':
      // Prefilled with whatever is stored, so this edits rather than retypes.
      return { ...state, nameModal: true, nameForm: action.current };
    case 'setNameForm':
      // Capped here as well as on write: the input cannot grow past what the
      // column will keep, so nothing is silently truncated after saving.
      return { ...state, nameForm: action.value.slice(0, NAME_MAX_LENGTH) };
    case 'closeNameSheet':
      return { ...state, nameModal: false, nameForm: '' };
    case 'pickVendorDay':
      return { ...state, vDay: action.index };

    case 'toggleVendorService':
      return { ...state, vOff: { ...state.vOff, [action.serviceId]: !state.vOff[action.serviceId] } };

    case 'openServiceModal':
      return { ...state, svcModal: true, svcForm: { name: '', price: '', dur: '' } };

    case 'closeServiceModal':
      return { ...state, svcModal: false };

    case 'setServiceForm':
      return {
        ...state,
        svcForm: { ...state.svcForm, [action.field]: clamp(action.value, MAX_FIELD_LENGTH) },
      };

    case 'saveService': {
      const name = state.svcForm.name.trim();
      if (!name) return state;
      const parsedPrice = Number.parseInt(state.svcForm.price, 10);
      const price = Number.isFinite(parsedPrice) && parsedPrice > 0 ? parsedPrice : 100;
      const newService: VendorService = {
        id: `x${Date.now()}`,
        name,
        ar: name,
        dur: state.svcForm.dur.trim() || '45 min',
        price,
        discount: 0,
        bookings: 'New',
      };
      return {
        ...state,
        extraServices: [...state.extraServices, newService],
        svcModal: false,
        svcForm: { name: '', price: '', dur: '' },
      };
    }

    case 'openStaffModal':
      return { ...state, staffModal: true, staffForm: { name: '', role: '' } };

    case 'closeStaffModal':
      return { ...state, staffModal: false };

    case 'setStaffForm':
      return {
        ...state,
        staffForm: { ...state.staffForm, [action.field]: clamp(action.value, MAX_FIELD_LENGTH) },
      };

    case 'saveStaff': {
      const name = state.staffForm.name.trim();
      if (!name) return state;
      const role = state.staffForm.role.trim();
      const newStaff: VendorStaff = {
        id: `x${Date.now()}`,
        name,
        arName: name,
        role: role || 'Team member',
        arRole: role || 'عضو فريق',
        rating: '—',
        todayCount: '0 today',
        initials: initialsFrom(name),
        tile: tile.sandFine,
      };
      return {
        ...state,
        extraStaff: [...state.extraStaff, newStaff],
        staffModal: false,
        staffForm: { name: '', role: '' },
      };
    }

    case 'goOnboarding':
      return { ...state, screen: 'v_onboard', obBack: action.from };

    case 'openAuth':
      // A fresh form each time: a half-typed number from a dismissed attempt
      // is never what the next one wants.
      return { ...state, authOpen: true, authReason: action.reason ?? null, authForm: emptyAuthForm };

    case 'closeAuth':
      return { ...state, authOpen: false, authReason: null, authForm: emptyAuthForm };

    case 'setAuthChannel':
      // Changing channel invalidates the identifier — a number is not an e-mail.
      return {
        ...state,
        authForm: { ...emptyAuthForm, channel: action.channel },
      };

    case 'setAuthIdentifier':
      return {
        ...state,
        authForm: {
          ...state.authForm,
          identifier: clamp(action.value, MAX_IDENTIFIER_LENGTH),
          error: null,
        },
      };

    case 'setAuthCode':
      return {
        ...state,
        authForm: { ...state.authForm, code: normalizeCode(action.value), error: null },
      };

    case 'authPending':
      return { ...state, authForm: { ...state.authForm, pending: true, error: null } };

    case 'authCodeSent':
      return {
        ...state,
        authForm: {
          ...state.authForm,
          step: 'code',
          // Show the normalised form — the customer typed "0512 345 678" but
          // the message went to "+966512345678", and that is what to confirm.
          identifier: action.identifier,
          // A resend clears digits already typed against the old passcode.
          code: '',
          pending: false,
          error: null,
          sentAt: action.at,
        },
      };

    case 'authFailed':
      return { ...state, authForm: { ...state.authForm, pending: false, error: action.failure } };

    case 'authEditIdentifier':
      return {
        ...state,
        authForm: { ...state.authForm, step: 'identifier', code: '', pending: false, error: null },
      };

    case 'authSucceeded':
      // The sheet floats over whatever screen opened it, so closing it is all
      // there is to do — the customer carries on where they left off.
      return { ...state, authOpen: false, authReason: null, authForm: emptyAuthForm };

    case 'setToast':
      return { ...state, toast: action.message };

    default:
      // Exhaustiveness guard: TypeScript errors here if an action is unhandled.
      return assertNever(action);
  }
}

/** Screens that show the customer tab bar and floating help button. */
/**
 * The longest search the app will hold. Long enough for any salon's full name
 * in either script, short enough that a paste of something else cannot become
 * the state the whole home screen renders from.
 */
export const SEARCH_MAX_LENGTH = 60;

export const CUSTOMER_TAB_SCREENS: CustomerScreen[] = ['home', 'bookings', 'profile', 'reviews'];

/** Screens that show the vendor tab bar. */
export const VENDOR_TAB_SCREENS: VendorScreen[] = [
  'v_dash',
  'v_calendar',
  'v_services',
  'v_more',
  'v_gallery',
  'v_staff',
  'v_reviews',
  'v_waitlist',
  'v_earnings',
];
