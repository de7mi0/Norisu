import { createContext, useContext, type Dispatch } from 'react';
import type { PublicReviews } from '../data/customerReviews';
import type { CropRect } from '../lib/images';
import type { Availability } from '../data/availability';
import type {
  AppointmentStatus,
  VendorDay,
  VendorReviews,
  WalkInDraft,
} from '../data/vendorBookings';
import type { CommissionState } from '../data/commission';
import type { AdminState } from '../data/admin';
import type { SalonPhoto } from '../data/photos';
import type { TimeBlock } from '../data/timeOff';
import type { MyWaitlist, SalonWaitlist, WaitlistRequest } from '../data/waitlist';
import type {
  DayHours,
  OwnerState,
  SalonDraft,
  ServiceDraft,
  StaffDraft,
} from '../data/owner';
import type { Action, AppState } from './appReducer';
import type { Dictionary } from '../i18n';
import type { Booking, CustomerScreen, Salon, Service, StaffMember } from '../types';
import type { AssistantAction, TopicKey } from './assistant';
import type { Inbox, Thread } from '../data/conversations';
import type { SessionValue } from './useSession';

/**
 * Where the catalogue on screen came from:
 *   demo    — the bundled sample data; no backend configured
 *   loading — the first fetch is in flight
 *   live    — read from Supabase
 *   error   — the backend was configured but unreachable, showing demo data
 */
export type CatalogSource = 'demo' | 'loading' | 'live' | 'error';

/**
 * The bookable date `offset` days from today, at midnight local time.
 *
 * This used to be a fixed 31 July 2026, which was harmless while bookings only
 * lived in the browser. Now that they are written to the database with real
 * timestamps, a frozen calendar would file every new appointment weeks in the
 * past and put it straight into the "past" tab.
 */
export function dateAtOffset(offset: number): Date {
  const date = new Date();
  date.setHours(0, 0, 0, 0);
  date.setDate(date.getDate() + offset);
  return date;
}

export interface AppContextValue {
  state: AppState;
  dispatch: Dispatch<Action>;

  /** Active dictionary and direction helpers. */
  t: Dictionary;
  isArabic: boolean;
  dir: 'rtl' | 'ltr';
  backIcon: string;
  arrow: string;
  chevron: string;
  money: (amount: number) => string;

  /** Where the salon catalogue currently comes from. */
  catalogSource: CatalogSource;
  /** Set when the backend was configured but could not be reached. */
  catalogError: string | null;
  salons: Salon[];
  /** Services and staff offered by the salon currently being viewed. */
  salonServices: Service[];
  salonStaff: StaffMember[];
  /** That salon's photographs, cover first. Empty for a salon with none. */
  salonPhotos: SalonPhoto[];

  salon: Salon;
  selectedServices: Service[];
  totals: {
    subtotal: number;
    total: number;
    savings: number;
    vat: number;
    grandTotal: number;
    /** Before discount, VAT included: the first line at checkout. */
    subtotalInclVat: number;
    /** The discount as it reaches a VAT-inclusive price. */
    savingsInclVat: number;
  };
  staffName: string;
  dateSummary: string;
  slotSummary: string;
  /** The times the salon can actually take, for the chosen day and staff. */
  availability: Availability;
  /**
   * Times the chosen stylist is busy at but somebody else at the salon is
   * free. Empty for "any professional", while moving a booking, and offline.
   */
  othersFree: ReadonlySet<string>;
  /** Take one of those times with whoever is free (switches to "any"). */
  pickSlotWithAnyone: (time: string) => void;

  /** The salon the signed-in user owns, if any. Drives the vendor portal. */
  owner: OwnerState;
  /**
   * That salon's appointments and figures for the day on screen — today on the
   * dashboard, the selected day on the calendar. `source` is `'demo'` when the
   * viewer owns no salon, which is what keeps the portal browsable for demos.
   */
  vendorDay: VendorDay;
  /** What the salon has taken off sale on the day being looked at. */
  timeBlocks: TimeBlock[];
  /** Marks a period unavailable. staffId null blocks the whole salon. */
  blockTime: (staffId: string | null, startsAt: Date, endsAt: Date, reason: string) => Promise<void>;
  /** Puts a blocked period back on sale. */
  unblockTime: (id: string) => Promise<void>;
  /**
   * The salon's own booking for somebody with no account — a walk-in at the
   * counter, or a caller. Refused by the database for anyone but the salon's
   * owner; the customer-facing sign-in gate is untouched by it.
   */
  addWalkIn: (draft: Omit<WalkInDraft, 'salonId'>) => Promise<void>;
  /** The salon's photographs, cover first. */
  photos: SalonPhoto[];
  /** True while one is being prepared and uploaded. */
  photoBusy: boolean;
  /** Uploads a photograph, cropped to `crop` when the owner framed it. */
  addPhoto: (file: File, crop?: CropRect) => Promise<void>;
  removePhoto: (photo: SalonPhoto) => Promise<void>;
  setCoverPhoto: (photoId: string) => Promise<void>;
  /** Writes what a photograph shows, in English and Arabic. True when saved. */
  describePhoto: (photoId: string, altEn: string, altAr: string) => Promise<boolean>;
  /** That salon's own reviews, unpublished ones included. */
  vendorReviews: VendorReviews;
  /**
   * Closes the salon this account owns. Detaches the owner and keeps the
   * business's records, which is what lets the account then be deleted.
   */
  closeMySalon: () => Promise<void>;
  /** What the salon owes Saloni this month and last. `'demo'` when it owns none. */
  commission: CommissionState;

  /** Saloni's own register of salons, and the four decisions on each. */
  admin: AdminState;
  adminVerify: (salonId: string, verified: boolean) => Promise<boolean>;
  adminPublish: (salonId: string, published: boolean) => Promise<boolean>;
  adminReject: (salonId: string, reason: string) => Promise<boolean>;
  adminClose: (salonId: string, reason: string) => Promise<boolean>;
  adminSetRate: (salonId: string, bps: number) => Promise<boolean>;
  /**
   * Moves one of the owner's appointments through its lifecycle. Which moves
   * are legal is decided by the database, not by the caller.
   */
  setAppointment: (bookingId: string, status: AppointmentStatus) => Promise<void>;
  /** Hands an appointment to another specialist; null means "any professional". */
  reassignTo: (bookingId: string, staffId: string | null) => Promise<void>;
  /** Answers a review. True once stored, so the form can close on success only. */
  answerReview: (reviewId: string, reply: string) => Promise<boolean>;

  /** What the signed-in customer is waiting for, and anything held for them. */
  myWaitlist: MyWaitlist;
  /** The owner's queue. `'demo'` when the viewer owns no salon. */
  salonWaitlist: SalonWaitlist;
  /** Puts the customer in the queue for a day, or a window inside it. */
  joinWaitlist: (request: WaitlistRequest) => Promise<void>;
  leaveWaitlist: (entryId: string) => Promise<void>;
  /** Takes an offered seat, booking it for real. */
  claimSeat: (offerId: string) => Promise<void>;
  /** The salon giving somebody longer. Refused when others are queued behind. */
  extendHold: (offerId: string) => Promise<void>;
  /** The salon sending a lapsed offer round again. */
  reoffer: (entryId: string) => Promise<void>;
  /**
   * Stores the signed-in customer's name on their profile. True once written;
   * the sheet stays open on false so nothing is typed twice.
   */
  saveMyName: (fullName: string) => Promise<boolean>;
  /** Changes the spacing between the times the booking screen offers. */
  setSlotStep: (minutes: number) => Promise<void>;
  /** Turns the salon's waitlist on or off. */
  setWaitlistEnabled: (enabled: boolean) => Promise<void>;
  /** Replaces one weekday's opening hours, or closes that day. */
  setDayHours: (day: DayHours) => Promise<void>;
  /** Registers a salon for the signed-in user. True once it exists. */
  registerSalon: (draft: SalonDraft) => Promise<boolean>;
  /** Updates the business profile of the salon they already own. */
  saveBusinessProfile: (draft: SalonDraft) => Promise<boolean>;
  /** Adds a service, or updates the one named. */
  saveService: (draft: ServiceDraft, serviceId?: string) => Promise<boolean>;
  /** Archives a service. Never deletes: bookings reference it. */
  removeService: (serviceId: string) => Promise<boolean>;
  /** The Live / Hidden switch. */
  toggleServiceLive: (serviceId: string, isActive: boolean) => Promise<boolean>;
  /** Adds a team member, or updates the one named. */
  saveStaff: (draft: StaffDraft, staffId?: string) => Promise<boolean>;
  /** Archives a team member. */
  removeStaff: (staffId: string) => Promise<boolean>;

  /** Who is signed in, and the profile row that goes with them. */
  session: SessionValue;
  /** Sends a passcode to the identifier currently typed into the sign-in sheet. */
  requestPasscode: () => void;
  /** Exchanges the typed passcode for a session. */
  submitPasscode: () => void;
  signOut: () => void;
  /**
   * Deletes the signed-in account for good. Required by both app stores, and
   * refused while the account owns a salon — see `delete_my_account()` (0016).
   */
  deleteAccount: () => Promise<void>;

  /** The two tabs of "My bookings", already split and sorted. */
  upcomingBookings: Booking[];
  pastBookings: Booking[];
  /**
   * True when bookings are being written to the database. False means there is
   * no backend or nobody signed in, and they live only in this browser.
   */
  bookingsPersisted: boolean;
  bookingsLoading: boolean;
  /** Reference of the booking just made, for the confirmation screen. */
  lastReference: string;
  /** Moves the booking being rescheduled to the slot now selected. */
  rescheduleBooking: () => Promise<void>;
  cancelBooking: (bookingId: string) => Promise<void>;
  /** The current salon's published reviews, for its Reviews screen. */
  publicReviews: PublicReviews;
  /** Writes the customer's review of a completed booking. True when saved. */
  submitReview: (booking: Booking, rating: number, body: string) => Promise<boolean>;

  /** Shows a transient toast; a second call replaces the first. */
  flash: (message: string) => void;
  sendBot: () => void;
  pickBotTopic: (key: TopicKey) => void;
  /** What a button under one of the assistant's messages does. */
  runBotAction: (action: AssistantAction) => void;

  /** This mode's conversations: the customer's own, a salon's, or Saloni's support. */
  inbox: Inbox;
  /** The messages of the conversation on screen. */
  thread: Thread;
  unreadMessages: number;
  /** The account's saved salons (0027), newest first. Empty when signed out. */
  savedIds: string[];
  /** Whether booking reminders are being sent (0028). */
  remindersOn: boolean;
  /** Asks for notification permission and registers this device. */
  enableReminders: () => Promise<void>;
  /** The salon owner's "Booking alerts" row: registers this device for push (0033). */
  enableBookingAlerts: () => Promise<void>;
  /** True while a remembered side of the app is being restored (the chooser waits). */
  modePending: boolean;
  /** Saves or unsaves; asks a signed-out visitor to sign in first. */
  toggleSave: (salonId: string) => Promise<void>;
  /** A conversation with a salon, or with Saloni when `salonId` is null. */
  openSalonChat: (
    salonId: string | null,
    options: { from: CustomerScreen; draft?: string },
  ) => Promise<void>;
  openInboxThread: (conversationId: string) => void;
  sendThreadMessage: () => Promise<void>;
  confirmBooking: () => void | Promise<void>;
  openConversation: (target: 'bot' | 'inbox') => void;
}

export const AppContext = createContext<AppContextValue | null>(null);

export function useApp(): AppContextValue {
  const context = useContext(AppContext);
  if (!context) throw new Error('useApp must be used inside <AppProvider>');
  return context;
}
