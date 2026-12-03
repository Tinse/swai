/*
 * Native HarmonyOS Calendar Kit Tool (`calendar`).
 * Implements full Calendar account and Event CRUD via @kit.CalendarKit (@ohos.calendarManager):
 * - Calendar accounts: list_calendars, create_calendar, update_calendar_config, delete_calendar
 * - Events: query_events (with recurring instance expansion), add_event, add_events,
 *           update_event (read-merge-write), delete_event (single/batch), edit_event_ui
 * - Lazy on-demand permission authorization (READ_CALENDAR / WRITE_CALENDAR)
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { calendarManager } from '@kit.CalendarKit';
import hilog from '@ohos.hilog';
import { ToolDefinition, ToolFunctionDefinition, ToolParameters, ToolProperty, ToolResult } from '../types';

const DOMAIN: number = 0x3F00;
const TAG: string = 'CalendarTool';

const CALENDAR_PERMISSIONS: Permissions[] = [
  'ohos.permission.READ_CALENDAR',
  'ohos.permission.WRITE_CALENDAR'
];

export interface CalendarPermissionResult {
  granted: boolean;
  missing: string[];
  errorMessage?: string;
}

export interface CalendarHandle {
  readonly id: number;
  getAccount(): calendarManager.CalendarAccount;
  getConfig(): calendarManager.CalendarConfig;
  setConfig(config: calendarManager.CalendarConfig): Promise<void>;
  addEvent(event: calendarManager.Event): Promise<number>;
  addEvents(events: calendarManager.Event[]): Promise<void>;
  updateEvent(event: calendarManager.Event): Promise<void>;
  deleteEvent(id: number): Promise<void>;
  deleteEvents(ids: number[]): Promise<void>;
  getEvents(filter?: calendarManager.EventFilter): Promise<calendarManager.Event[]>;
  queryEventInstances(start: number, end: number, ids?: number[]): Promise<calendarManager.Event[]>;
}

export interface CalendarManagerHandle {
  getCalendar(account?: calendarManager.CalendarAccount): Promise<CalendarHandle>;
  getAllCalendars(): Promise<CalendarHandle[]>;
  createCalendar(account: calendarManager.CalendarAccount): Promise<CalendarHandle>;
  deleteCalendar(calendar: CalendarHandle): Promise<void>;
  editEvent(event: calendarManager.Event): Promise<number>;
}

export interface CalendarServiceProvider {
  ensurePermissions(): Promise<CalendarPermissionResult>;
  getManager(): CalendarManagerHandle | null;
  filterById(ids: number[]): calendarManager.EventFilter;
  filterByTime(start: number, end: number): calendarManager.EventFilter;
  filterByTitle(title: string): calendarManager.EventFilter;
}

class NativeCalendarHandle implements CalendarHandle {
  private readonly raw: calendarManager.Calendar;
  readonly id: number;

  constructor(raw: calendarManager.Calendar) {
    this.raw = raw;
    this.id = raw.id;
  }

  getRaw(): calendarManager.Calendar {
    return this.raw;
  }

  getAccount(): calendarManager.CalendarAccount {
    return this.raw.getAccount();
  }

  getConfig(): calendarManager.CalendarConfig {
    return this.raw.getConfig();
  }

  async setConfig(config: calendarManager.CalendarConfig): Promise<void> {
    await this.raw.setConfig(config);
  }

  async addEvent(event: calendarManager.Event): Promise<number> {
    return await this.raw.addEvent(event);
  }

  async addEvents(events: calendarManager.Event[]): Promise<void> {
    await this.raw.addEvents(events);
  }

  async updateEvent(event: calendarManager.Event): Promise<void> {
    await this.raw.updateEvent(event);
  }

  async deleteEvent(id: number): Promise<void> {
    await this.raw.deleteEvent(id);
  }

  async deleteEvents(ids: number[]): Promise<void> {
    await this.raw.deleteEvents(ids);
  }

  async getEvents(filter?: calendarManager.EventFilter): Promise<calendarManager.Event[]> {
    if (filter !== undefined) {
      return await this.raw.getEvents(filter);
    }
    return await this.raw.getEvents();
  }

  async queryEventInstances(start: number, end: number, ids?: number[]): Promise<calendarManager.Event[]> {
    if (ids !== undefined && ids.length > 0) {
      return await this.raw.queryEventInstances(start, end, ids);
    }
    return await this.raw.queryEventInstances(start, end);
  }
}

class NativeCalendarManagerHandle implements CalendarManagerHandle {
  private readonly raw: calendarManager.CalendarManager;

  constructor(raw: calendarManager.CalendarManager) {
    this.raw = raw;
  }

  async getCalendar(account?: calendarManager.CalendarAccount): Promise<CalendarHandle> {
    const cal = account !== undefined
      ? await this.raw.getCalendar(account)
      : await this.raw.getCalendar();
    return new NativeCalendarHandle(cal);
  }

  async getAllCalendars(): Promise<CalendarHandle[]> {
    const list = await this.raw.getAllCalendars();
    const wrapped: CalendarHandle[] = [];
    for (let i = 0; i < list.length; i++) {
      wrapped.push(new NativeCalendarHandle(list[i]));
    }
    return wrapped;
  }

  async createCalendar(account: calendarManager.CalendarAccount): Promise<CalendarHandle> {
    const cal = await this.raw.createCalendar(account);
    return new NativeCalendarHandle(cal);
  }

  async deleteCalendar(calendar: CalendarHandle): Promise<void> {
    if (calendar instanceof NativeCalendarHandle) {
      await this.raw.deleteCalendar(calendar.getRaw());
      return;
    }
    const target = await this.raw.getCalendar(calendar.getAccount());
    await this.raw.deleteCalendar(target);
  }

  async editEvent(event: calendarManager.Event): Promise<number> {
    return await this.raw.editEvent(event);
  }
}

interface SerializedCalendarInfo {
  id: number;
  name: string;
  type: string;
  displayName: string;
  enableReminder: boolean;
  color?: number | string;
  isDefault: boolean;
}

interface SerializedLocationInfo {
  location?: string;
  longitude?: number;
  latitude?: number;
}

interface SerializedAttendeeInfo {
  name: string;
  email: string;
  role?: string;
}

interface SerializedRecurrenceInfo {
  frequency: string;
  interval?: number;
  count?: number;
  expire?: number;
  expireIso?: string;
  daysOfWeek?: number[];
  daysOfMonth?: number[];
  daysOfYear?: number[];
  weeksOfMonth?: number[];
  weeksOfYear?: number[];
  monthsOfYear?: number[];
  excludedDates?: number[];
}

interface SerializedEventInfo {
  id?: number;
  calendarId: number;
  calendarName: string;
  title: string;
  type: string;
  startTime: number;
  startIso: string;
  endTime: number;
  endIso: string;
  instanceStartTime?: number;
  instanceStartIso?: string;
  instanceEndTime?: number;
  instanceEndIso?: string;
  isAllDay: boolean;
  isLunar?: boolean;
  timeZone?: string;
  description?: string;
  location?: SerializedLocationInfo;
  reminderMinutes?: number[];
  attendees?: SerializedAttendeeInfo[];
  recurrence?: SerializedRecurrenceInfo;
  identifier?: string;
}

interface ResolvedEventWithCalendar {
  calendar: CalendarHandle;
  event: calendarManager.Event;
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

/**
 * Formats an epoch millisecond timestamp into a readable local ISO-8601 string with offset.
 */
export function formatLocalIso(epochMs: number): string {
  const d = new Date(epochMs);
  if (Number.isNaN(d.getTime())) {
    return '';
  }
  const offsetMin = -d.getTimezoneOffset();
  const sign = offsetMin >= 0 ? '+' : '-';
  const absOff = Math.abs(offsetMin);
  const offH = pad2(Math.floor(absOff / 60));
  const offM = pad2(absOff % 60);
  return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}T${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}${sign}${offH}:${offM}`;
}

/**
 * Parses epoch ms, 10-digit Unix seconds, ISO-8601 strings, or local "YYYY-MM-DD[ HH:mm[:ss]]" into epoch ms.
 */
export function parseCalendarTimestamp(raw: Object | undefined): number | null {
  if (raw === undefined || raw === null) {
    return null;
  }
  if (typeof raw === 'number') {
    if (!Number.isFinite(raw)) {
      return null;
    }
    // Convert 10-digit Unix seconds to milliseconds automatically
    if (raw >= 1000000000 && raw < 100000000000) {
      return Math.round(raw * 1000);
    }
    return Math.round(raw);
  }
  if (typeof raw !== 'string') {
    return null;
  }
  const trimmed = raw.trim();
  if (trimmed.length === 0) {
    return null;
  }
  if (/^-?\d+(\.\d+)?$/.test(trimmed)) {
    const num = Number(trimmed);
    if (!Number.isFinite(num)) {
      return null;
    }
    if (num >= 1000000000 && num < 100000000000) {
      return Math.round(num * 1000);
    }
    return Math.round(num);
  }

  // Local date-only: YYYY-MM-DD -> local 00:00:00
  const dateOnlyMatch = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(trimmed);
  if (dateOnlyMatch) {
    const y = Number(dateOnlyMatch[1]);
    const m = Number(dateOnlyMatch[2]);
    const d = Number(dateOnlyMatch[3]);
    const dt = new Date(y, m - 1, d, 0, 0, 0, 0);
    if (dt.getFullYear() !== y || dt.getMonth() !== m - 1 || dt.getDate() !== d) {
      return null;
    }
    return dt.getTime();
  }

  // Local datetime without explicit timezone: YYYY-MM-DD HH:mm[:ss] or YYYY-MM-DDTHH:mm[:ss]
  const localDtMatch = /^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?$/.exec(trimmed);
  if (localDtMatch) {
    const y = Number(localDtMatch[1]);
    const m = Number(localDtMatch[2]);
    const d = Number(localDtMatch[3]);
    const hh = Number(localDtMatch[4]);
    const mm = Number(localDtMatch[5]);
    const ss = localDtMatch[6] ? Number(localDtMatch[6]) : 0;
    if (hh > 23 || mm > 59 || ss > 59) {
      return null;
    }
    const dt = new Date(y, m - 1, d, hh, mm, ss, 0);
    if (dt.getFullYear() !== y || dt.getMonth() !== m - 1 || dt.getDate() !== d) {
      return null;
    }
    return dt.getTime();
  }

  // Standard ISO-8601 with timezone offset (e.g. 2026-12-04T15:00:00+08:00 or Z)
  const parsed = Date.parse(trimmed);
  if (!Number.isNaN(parsed)) {
    return parsed;
  }
  return null;
}

class DefaultCalendarProvider implements CalendarServiceProvider {
  private permissionRequestPromise: Promise<CalendarPermissionResult> | null = null;

  private getAbilityContext(): common.UIAbilityContext | null {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    return ctx ?? null;
  }

  private getMissingPermissions(ctx: common.UIAbilityContext): Permissions[] {
    const tokenId = ctx.applicationInfo?.accessTokenId;
    if (!tokenId || tokenId <= 0) {
      return [...CALENDAR_PERMISSIONS];
    }
    const atManager = abilityAccessCtrl.createAtManager();
    const missing: Permissions[] = [];
    for (let i = 0; i < CALENDAR_PERMISSIONS.length; i++) {
      const perm = CALENDAR_PERMISSIONS[i];
      try {
        const status = atManager.checkAccessTokenSync(tokenId, perm);
        if (status !== abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
          missing.push(perm);
        }
      } catch (_e) {
        missing.push(perm);
      }
    }
    return missing;
  }

  async ensurePermissions(): Promise<CalendarPermissionResult> {
    const ctx = this.getAbilityContext();
    if (!ctx) {
      return {
        granted: false,
        missing: CALENDAR_PERMISSIONS.map((p: Permissions) => `${p}`),
        errorMessage: 'UIAbilityContext is unavailable; open Swai foreground window first.'
      };
    }

    const missing = this.getMissingPermissions(ctx);
    if (missing.length === 0) {
      return { granted: true, missing: [] };
    }

    if (this.permissionRequestPromise !== null) {
      return await this.permissionRequestPromise;
    }

    this.permissionRequestPromise = (async (): Promise<CalendarPermissionResult> => {
      try {
        const atManager = abilityAccessCtrl.createAtManager();
        const res = await atManager.requestPermissionsFromUser(ctx, missing);
        const denied: string[] = [];
        for (let i = 0; i < missing.length; i++) {
          const authCode = i < res.authResults.length ? res.authResults[i] : -1;
          if (authCode !== 0) {
            denied.push(`${missing[i]}`);
          }
        }
        if (denied.length === 0) {
          hilog.info(DOMAIN, TAG, 'Calendar permissions granted by user.');
          return { granted: true, missing: [] };
        }
        return {
          granted: false,
          missing: denied,
          errorMessage: `Permission denied (201): missing ${denied.join(', ')}. Please allow Calendar access for Swai in System Settings > Apps > Swai > Permissions.`
        };
      } catch (err) {
        const bErr = err as BusinessError;
        const code = bErr.code ?? -1;
        const msg = bErr.message ?? `${err}`;
        hilog.warn(DOMAIN, TAG, 'requestPermissionsFromUser failed: code=%{public}d msg=%{public}s', code, msg);
        return {
          granted: false,
          missing: missing.map((p: Permissions) => `${p}`),
          errorMessage: `Failed to request calendar permissions (code ${code}): ${msg}`
        };
      } finally {
        this.permissionRequestPromise = null;
      }
    })();

    return await this.permissionRequestPromise;
  }

  getManager(): CalendarManagerHandle | null {
    const ctx = this.getAbilityContext();
    if (!ctx) {
      return null;
    }
    const rawMgr = calendarManager.getCalendarManager(ctx);
    return new NativeCalendarManagerHandle(rawMgr);
  }

  filterById(ids: number[]): calendarManager.EventFilter {
    return calendarManager.EventFilter.filterById(ids);
  }

  filterByTime(start: number, end: number): calendarManager.EventFilter {
    return calendarManager.EventFilter.filterByTime(start, end);
  }

  filterByTitle(title: string): calendarManager.EventFilter {
    return calendarManager.EventFilter.filterByTitle(title);
  }
}

export class CalendarTool {
  private static readonly defaultProvider: DefaultCalendarProvider = new DefaultCalendarProvider();
  private static customProvider: CalendarServiceProvider | null = null;

  static setCustomProvider(provider: CalendarServiceProvider | null): void {
    CalendarTool.customProvider = provider;
  }

  private static getProvider(): CalendarServiceProvider {
    return CalendarTool.customProvider ?? CalendarTool.defaultProvider;
  }

  static getDefinition(): ToolDefinition {
    const props: Record<string, ToolProperty> = {
      'action': new ToolProperty(
        'string',
        'Calendar operation to perform: list_calendars, create_calendar, update_calendar_config, delete_calendar, query_events, add_event, add_events, update_event, delete_event, edit_event_ui.'
      ),
      'calendar_id': new ToolProperty('number', 'Optional target calendar ID.'),
      'calendar_name': new ToolProperty('string', 'Optional target calendar account name or display name.'),
      'name': new ToolProperty('string', 'Calendar account name for create_calendar.'),
      'display_name': new ToolProperty('string', 'Calendar display name for create_calendar.'),
      'calendar_type': new ToolProperty('string', 'Calendar type: local, email, birthday, caldav, subscribed.'),
      'enable_reminder': new ToolProperty('boolean', 'Whether the calendar enables reminders.'),
      'color': new ToolProperty('string', 'Calendar color hex string or numeric color value.'),
      'event_id': new ToolProperty('number', 'Event ID for update_event or delete_event.'),
      'event_ids': new ToolProperty('array', 'Array of event IDs for query_events or batch delete_event.'),
      'title': new ToolProperty('string', 'Event title (used in add_event, update_event, edit_event_ui, or query_events filter).'),
      'start_time': new ToolProperty('string', 'Start time as ISO-8601 string (e.g. 2026-12-04T15:00:00+08:00), "YYYY-MM-DD HH:mm", or Unix epoch ms.'),
      'end_time': new ToolProperty('string', 'End time as ISO-8601 string, "YYYY-MM-DD HH:mm", or Unix epoch ms.'),
      'event_type': new ToolProperty('string', 'Event type: "normal" (default) or "important" (anniversary/important day).'),
      'is_all_day': new ToolProperty('boolean', 'Whether the event is an all-day event.'),
      'is_lunar': new ToolProperty('boolean', 'Whether the event uses lunar calendar.'),
      'description': new ToolProperty('string', 'Event description / notes.'),
      'location': new ToolProperty('string', 'Location text or object {location, longitude, latitude}.'),
      'time_zone': new ToolProperty('string', 'IANA timezone string (default "Asia/Shanghai").'),
      'reminder_minutes': new ToolProperty('array', 'Reminder offsets in minutes before start_time, e.g. [15] or [0, 30].'),
      'attendees': new ToolProperty('array', 'Attendees array: [{name, email, role?}].'),
      'recurrence': new ToolProperty('object', 'Recurrence rule: {frequency: "daily"|"weekly"|"monthly"|"yearly", interval?, count?, expire?, days_of_week?, days_of_month?}.'),
      'identifier': new ToolProperty('string', 'Optional unique identifier string for the event.'),
      'events': new ToolProperty('array', 'Array of event payloads for add_events.'),
      'expand_recurring': new ToolProperty('boolean', 'For query_events with start_time & end_time: expand repeating instances (default true).')
    };
    const params = new ToolParameters(props, ['action']);
    const func = new ToolFunctionDefinition(
      'calendar',
      'Manage HarmonyOS system calendars and events via Calendar Kit (@kit.CalendarKit): list/create/configure/delete calendar accounts and query/add/update/delete events with reminders and recurrence.',
      params
    );
    return new ToolDefinition(func);
  }

  private static fail(toolCallId: string, message: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'calendar',
      output: '',
      error: message,
      isError: true
    };
  }

  private static ok(toolCallId: string, output: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'calendar',
      output: output,
      isError: false
    };
  }

  private static parseCalendarType(raw: Object | undefined): calendarManager.CalendarType {
    const val = typeof raw === 'string' ? raw.trim().toLowerCase() : '';
    switch (val) {
      case 'email':
        return calendarManager.CalendarType.EMAIL;
      case 'birthday':
        return calendarManager.CalendarType.BIRTHDAY;
      case 'caldav':
        return calendarManager.CalendarType.CALDAV;
      case 'subscribed':
        return calendarManager.CalendarType.SUBSCRIBED;
      default:
        return calendarManager.CalendarType.LOCAL;
    }
  }

  private static parseEventType(raw: Object | undefined, fallback: calendarManager.EventType): calendarManager.EventType {
    if (typeof raw === 'number') {
      return raw === 1 ? calendarManager.EventType.IMPORTANT : calendarManager.EventType.NORMAL;
    }
    if (typeof raw === 'string') {
      const lower = raw.trim().toLowerCase();
      if (lower === 'important' || lower === '1') {
        return calendarManager.EventType.IMPORTANT;
      }
      if (lower === 'normal' || lower === '0') {
        return calendarManager.EventType.NORMAL;
      }
    }
    return fallback;
  }

  private static parseFrequency(raw: Object | undefined): calendarManager.RecurrenceFrequency | null {
    if (typeof raw === 'number') {
      if (raw === 0) return calendarManager.RecurrenceFrequency.YEARLY;
      if (raw === 1) return calendarManager.RecurrenceFrequency.MONTHLY;
      if (raw === 2) return calendarManager.RecurrenceFrequency.WEEKLY;
      if (raw === 3) return calendarManager.RecurrenceFrequency.DAILY;
      return null;
    }
    if (typeof raw === 'string') {
      const lower = raw.trim().toLowerCase();
      if (lower === 'yearly' || lower === 'year') return calendarManager.RecurrenceFrequency.YEARLY;
      if (lower === 'monthly' || lower === 'month') return calendarManager.RecurrenceFrequency.MONTHLY;
      if (lower === 'weekly' || lower === 'week') return calendarManager.RecurrenceFrequency.WEEKLY;
      if (lower === 'daily' || lower === 'day') return calendarManager.RecurrenceFrequency.DAILY;
    }
    return null;
  }

  private static formatFrequency(freq: calendarManager.RecurrenceFrequency): string {
    switch (freq) {
      case calendarManager.RecurrenceFrequency.YEARLY:
        return 'yearly';
      case calendarManager.RecurrenceFrequency.MONTHLY:
        return 'monthly';
      case calendarManager.RecurrenceFrequency.WEEKLY:
        return 'weekly';
      case calendarManager.RecurrenceFrequency.DAILY:
        return 'daily';
      default:
        return `${freq}`;
    }
  }

  private static parseNumberArray(raw: Object | undefined): number[] | undefined {
    if (!Array.isArray(raw)) {
      return undefined;
    }
    const items = raw as Object[];
    const result: number[] = [];
    for (let i = 0; i < items.length; i++) {
      const n = Number(items[i]);
      if (Number.isFinite(n)) {
        result.push(Math.round(n));
      }
    }
    return result;
  }

  private static parseLocation(raw: Object | undefined): calendarManager.Location | undefined {
    if (raw === undefined || raw === null) {
      return undefined;
    }
    if (typeof raw === 'string') {
      const text = raw.trim();
      if (text.length === 0) {
        return undefined;
      }
      const loc: calendarManager.Location = { location: text };
      return loc;
    }
    if (typeof raw === 'object') {
      const rec = raw as Record<string, Object>;
      const loc: calendarManager.Location = {};
      if (typeof rec['location'] === 'string' && (rec['location'] as string).trim().length > 0) {
        loc.location = (rec['location'] as string).trim();
      }
      if (typeof rec['longitude'] === 'number' && Number.isFinite(rec['longitude'] as number)) {
        loc.longitude = rec['longitude'] as number;
      }
      if (typeof rec['latitude'] === 'number' && Number.isFinite(rec['latitude'] as number)) {
        loc.latitude = rec['latitude'] as number;
      }
      if (loc.location !== undefined || loc.longitude !== undefined || loc.latitude !== undefined) {
        return loc;
      }
    }
    return undefined;
  }

  private static parseAttendees(raw: Object | undefined): calendarManager.Attendee[] | undefined {
    if (!Array.isArray(raw)) {
      return undefined;
    }
    const items = raw as Object[];
    const attendees: calendarManager.Attendee[] = [];
    for (let i = 0; i < items.length; i++) {
      const entry = items[i];
      if (!entry || typeof entry !== 'object') {
        continue;
      }
      const rec = entry as Record<string, Object>;
      const name = typeof rec['name'] === 'string' ? (rec['name'] as string).trim() : '';
      const email = typeof rec['email'] === 'string' ? (rec['email'] as string).trim() : '';
      if (name.length === 0 && email.length === 0) {
        continue;
      }
      const attendee: calendarManager.Attendee = {
        name: name.length > 0 ? name : email,
        email: email
      };
      if (typeof rec['role'] === 'string') {
        const r = (rec['role'] as string).trim().toLowerCase();
        if (r === 'organizer') {
          attendee.role = calendarManager.AttendeeRole.ORGANIZER;
        } else if (r === 'participant') {
          attendee.role = calendarManager.AttendeeRole.PARTICIPANT;
        }
      }
      attendees.push(attendee);
    }
    return attendees.length > 0 ? attendees : undefined;
  }

  private static parseRecurrence(raw: Object | undefined): calendarManager.RecurrenceRule | undefined {
    if (!raw || typeof raw !== 'object') {
      return undefined;
    }
    const rec = raw as Record<string, Object>;
    const freqRaw = rec['frequency'] ?? rec['recurrenceFrequency'];
    const freq = CalendarTool.parseFrequency(freqRaw);
    if (freq === null) {
      return undefined;
    }
    const rule: calendarManager.RecurrenceRule = {
      recurrenceFrequency: freq
    };
    const interval = rec['interval'];
    if (typeof interval === 'number' && Number.isFinite(interval) && interval >= 1) {
      rule.interval = Math.round(interval);
    }
    const count = rec['count'];
    if (typeof count === 'number' && Number.isFinite(count) && count >= 1) {
      rule.count = Math.round(count);
    }
    const expireRaw = rec['expire'];
    if (expireRaw !== undefined && expireRaw !== null) {
      const expireMs = parseCalendarTimestamp(expireRaw);
      if (expireMs !== null) {
        rule.expire = expireMs;
      }
    }
    const daysOfWeek = CalendarTool.parseNumberArray(rec['days_of_week'] ?? rec['daysOfWeek']);
    if (daysOfWeek && daysOfWeek.length > 0) {
      rule.daysOfWeek = daysOfWeek;
    }
    const daysOfMonth = CalendarTool.parseNumberArray(rec['days_of_month'] ?? rec['daysOfMonth']);
    if (daysOfMonth && daysOfMonth.length > 0) {
      rule.daysOfMonth = daysOfMonth;
    }
    const daysOfYear = CalendarTool.parseNumberArray(rec['days_of_year'] ?? rec['daysOfYear']);
    if (daysOfYear && daysOfYear.length > 0) {
      rule.daysOfYear = daysOfYear;
    }
    const weeksOfMonth = CalendarTool.parseNumberArray(rec['weeks_of_month'] ?? rec['weeksOfMonth']);
    if (weeksOfMonth && weeksOfMonth.length > 0) {
      rule.weeksOfMonth = weeksOfMonth;
    }
    const weeksOfYear = CalendarTool.parseNumberArray(rec['weeks_of_year'] ?? rec['weeksOfYear']);
    if (weeksOfYear && weeksOfYear.length > 0) {
      rule.weeksOfYear = weeksOfYear;
    }
    const monthsOfYear = CalendarTool.parseNumberArray(rec['months_of_year'] ?? rec['monthsOfYear']);
    if (monthsOfYear && monthsOfYear.length > 0) {
      rule.monthsOfYear = monthsOfYear;
    }
    const excludedDates = CalendarTool.parseNumberArray(rec['excluded_dates'] ?? rec['excludedDates']);
    if (excludedDates && excludedDates.length > 0) {
      rule.excludedDates = excludedDates;
    }
    return rule;
  }

  private static serializeCalendar(cal: CalendarHandle, defaultCalId: number): SerializedCalendarInfo {
    const acc = cal.getAccount();
    let enableReminder = true;
    let color: number | string | undefined = undefined;
    try {
      const cfg = cal.getConfig();
      if (cfg.enableReminder !== undefined) {
        enableReminder = cfg.enableReminder;
      }
      color = cfg.color;
    } catch (_cfgErr) {
      // ignore if config unavailable
    }
    const info: SerializedCalendarInfo = {
      id: cal.id,
      name: acc.name ?? '',
      type: `${acc.type ?? 'local'}`,
      displayName: acc.displayName ?? acc.name ?? '',
      enableReminder: enableReminder,
      isDefault: cal.id === defaultCalId
    };
    if (color !== undefined) {
      info.color = color;
    }
    return info;
  }

  private static serializeEvent(ev: calendarManager.Event, cal: CalendarHandle): SerializedEventInfo {
    const acc = cal.getAccount();
    const calName = (acc.displayName && acc.displayName.length > 0) ? acc.displayName : (acc.name ?? `calendar#${cal.id}`);
    const info: SerializedEventInfo = {
      id: ev.id,
      calendarId: cal.id,
      calendarName: calName,
      title: ev.title ?? '(无标题)',
      type: ev.type === calendarManager.EventType.IMPORTANT ? 'important' : 'normal',
      startTime: ev.startTime,
      startIso: formatLocalIso(ev.startTime),
      endTime: ev.endTime,
      endIso: formatLocalIso(ev.endTime),
      isAllDay: Boolean(ev.isAllDay)
    };
    if (ev.instanceStartTime !== undefined) {
      info.instanceStartTime = ev.instanceStartTime;
      info.instanceStartIso = formatLocalIso(ev.instanceStartTime);
    }
    if (ev.instanceEndTime !== undefined) {
      info.instanceEndTime = ev.instanceEndTime;
      info.instanceEndIso = formatLocalIso(ev.instanceEndTime);
    }
    if (ev.isLunar !== undefined) {
      info.isLunar = ev.isLunar;
    }
    if (ev.timeZone !== undefined && ev.timeZone.length > 0) {
      info.timeZone = ev.timeZone;
    }
    if (ev.description !== undefined && ev.description.length > 0) {
      info.description = ev.description;
    }
    if (ev.location !== undefined) {
      const loc: SerializedLocationInfo = {};
      if (ev.location.location !== undefined) loc.location = ev.location.location;
      if (ev.location.longitude !== undefined) loc.longitude = ev.location.longitude;
      if (ev.location.latitude !== undefined) loc.latitude = ev.location.latitude;
      if (loc.location !== undefined || loc.longitude !== undefined || loc.latitude !== undefined) {
        info.location = loc;
      }
    }
    if (ev.reminderTime !== undefined && ev.reminderTime.length > 0) {
      info.reminderMinutes = ev.reminderTime;
    }
    if (ev.attendee !== undefined && ev.attendee.length > 0) {
      const attList: SerializedAttendeeInfo[] = [];
      for (let i = 0; i < ev.attendee.length; i++) {
        const a = ev.attendee[i];
        const att: SerializedAttendeeInfo = { name: a.name, email: a.email };
        if (a.role !== undefined) {
          att.role = `${a.role}`;
        }
        attList.push(att);
      }
      info.attendees = attList;
    }
    if (ev.recurrenceRule !== undefined) {
      const rr = ev.recurrenceRule;
      const rInfo: SerializedRecurrenceInfo = {
        frequency: CalendarTool.formatFrequency(rr.recurrenceFrequency)
      };
      if (rr.interval !== undefined) rInfo.interval = rr.interval;
      if (rr.count !== undefined) rInfo.count = rr.count;
      if (rr.expire !== undefined) {
        rInfo.expire = rr.expire;
        rInfo.expireIso = formatLocalIso(rr.expire);
      }
      if (rr.daysOfWeek !== undefined) rInfo.daysOfWeek = rr.daysOfWeek;
      if (rr.daysOfMonth !== undefined) rInfo.daysOfMonth = rr.daysOfMonth;
      if (rr.daysOfYear !== undefined) rInfo.daysOfYear = rr.daysOfYear;
      if (rr.weeksOfMonth !== undefined) rInfo.weeksOfMonth = rr.weeksOfMonth;
      if (rr.weeksOfYear !== undefined) rInfo.weeksOfYear = rr.weeksOfYear;
      if (rr.monthsOfYear !== undefined) rInfo.monthsOfYear = rr.monthsOfYear;
      if (rr.excludedDates !== undefined) rInfo.excludedDates = rr.excludedDates;
      info.recurrence = rInfo;
    }
    if (ev.identifier !== undefined && ev.identifier.length > 0) {
      info.identifier = ev.identifier;
    }
    return info;
  }

  private static async getAllCalendarsSafe(mgr: CalendarManagerHandle): Promise<CalendarHandle[]> {
    try {
      const all = await mgr.getAllCalendars();
      if (all && all.length > 0) {
        return all;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'getAllCalendars fallback to default calendar: %{public}s', `${err}`);
    }
    const defCal = await mgr.getCalendar();
    return [defCal];
  }

  private static async resolveTargetCalendar(
    mgr: CalendarManagerHandle,
    args: Record<string, Object>
  ): Promise<CalendarHandle | null> {
    const rawId = args['calendar_id'];
    const rawName = typeof args['calendar_name'] === 'string' ? (args['calendar_name'] as string).trim() : '';

    if (rawId === undefined && rawName.length === 0) {
      return await mgr.getCalendar();
    }

    const all = await CalendarTool.getAllCalendarsSafe(mgr);
    if (rawId !== undefined && rawId !== null) {
      const targetId = Number(rawId);
      if (Number.isFinite(targetId)) {
        for (let i = 0; i < all.length; i++) {
          if (all[i].id === targetId) {
            return all[i];
          }
        }
      }
      return null;
    }

    const lowerName = rawName.toLowerCase();
    for (let i = 0; i < all.length; i++) {
      const acc = all[i].getAccount();
      const accName = (acc.name ?? '').toLowerCase();
      const accDisplay = (acc.displayName ?? '').toLowerCase();
      if (accName === lowerName || accDisplay === lowerName) {
        return all[i];
      }
    }
    return null;
  }

  private static buildNewEvent(args: Record<string, Object>): calendarManager.Event | string {
    const title = typeof args['title'] === 'string' ? (args['title'] as string).trim() : '';
    if (title.length === 0) {
      return 'Missing required argument: title';
    }
    const startMs = parseCalendarTimestamp(args['start_time']);
    if (startMs === null) {
      return 'Missing or invalid argument: start_time (expected ISO-8601 string or epoch ms)';
    }

    const isAllDay = args['is_all_day'] === true;
    let endMs: number | null = parseCalendarTimestamp(args['end_time']);
    if (endMs === null) {
      if (args['end_time'] !== undefined && args['end_time'] !== null && `${args['end_time']}`.trim().length > 0) {
        return 'Invalid argument: end_time (expected ISO-8601 string or epoch ms)';
      }
      // Default duration: 24h for all-day event, 1h for normal event
      endMs = isAllDay ? (startMs + 24 * 60 * 60 * 1000) : (startMs + 60 * 60 * 1000);
    }
    if (endMs < startMs) {
      return `Invalid time range: end_time (${formatLocalIso(endMs)}) must be >= start_time (${formatLocalIso(startMs)}).`;
    }

    const ev: calendarManager.Event = {
      title: title,
      type: CalendarTool.parseEventType(args['event_type'] ?? args['type'], calendarManager.EventType.NORMAL),
      startTime: startMs,
      endTime: endMs,
      isAllDay: isAllDay
    };

    const tz = typeof args['time_zone'] === 'string' && (args['time_zone'] as string).trim().length > 0
      ? (args['time_zone'] as string).trim()
      : 'Asia/Shanghai';
    ev.timeZone = tz;

    if (typeof args['description'] === 'string') {
      ev.description = args['description'] as string;
    }
    const loc = CalendarTool.parseLocation(args['location']);
    if (loc !== undefined) {
      ev.location = loc;
    }
    const reminders = CalendarTool.parseNumberArray(args['reminder_minutes'] ?? args['reminderTime']);
    if (reminders !== undefined && reminders.length > 0) {
      ev.reminderTime = reminders;
    }
    const attendees = CalendarTool.parseAttendees(args['attendees'] ?? args['attendee']);
    if (attendees !== undefined) {
      ev.attendee = attendees;
    }
    const recurrence = CalendarTool.parseRecurrence(args['recurrence'] ?? args['recurrenceRule']);
    if (recurrence !== undefined) {
      ev.recurrenceRule = recurrence;
    }
    if (typeof args['is_lunar'] === 'boolean') {
      ev.isLunar = args['is_lunar'] as boolean;
    }
    if (typeof args['identifier'] === 'string' && (args['identifier'] as string).trim().length > 0) {
      ev.identifier = (args['identifier'] as string).trim();
    }
    return ev;
  }

  private static async findEventById(
    provider: CalendarServiceProvider,
    mgr: CalendarManagerHandle,
    eventId: number,
    args: Record<string, Object>
  ): Promise<ResolvedEventWithCalendar | null> {
    const hasCalFilter = args['calendar_id'] !== undefined ||
      (typeof args['calendar_name'] === 'string' && (args['calendar_name'] as string).trim().length > 0);
    const calendars: CalendarHandle[] = [];
    if (hasCalFilter) {
      const target = await CalendarTool.resolveTargetCalendar(mgr, args);
      if (target) {
        calendars.push(target);
      }
    } else {
      const all = await CalendarTool.getAllCalendarsSafe(mgr);
      for (let i = 0; i < all.length; i++) {
        calendars.push(all[i]);
      }
    }

    const filter = provider.filterById([eventId]);
    for (let i = 0; i < calendars.length; i++) {
      const cal = calendars[i];
      try {
        const found = await cal.getEvents(filter);
        for (let j = 0; j < found.length; j++) {
          if (found[j].id === eventId) {
            return { calendar: cal, event: found[j] };
          }
        }
      } catch (_err) {
        // continue searching remaining calendars
      }
    }
    return null;
  }

  private static formatError(action: string, err: Object): string {
    const bErr = err as BusinessError;
    const code = bErr?.code;
    const msg = bErr?.message ?? `${err}`;
    if (code === 201) {
      return `Calendar action "${action}" failed with error 201 (Permission denied): ${msg}. Please grant Calendar read/write permission to Swai in System Settings.`;
    }
    if (code !== undefined) {
      return `Calendar action "${action}" failed (code ${code}): ${msg}`;
    }
    return `Calendar action "${action}" failed: ${msg}`;
  }

  static async execute(toolCallId: string, args: Record<string, Object>): Promise<ToolResult> {
    const action = typeof args['action'] === 'string' ? (args['action'] as string).trim().toLowerCase() : '';
    if (action.length === 0) {
      return CalendarTool.fail(toolCallId, 'Missing required argument: action');
    }

    const provider = CalendarTool.getProvider();
    const perm = await provider.ensurePermissions();
    if (!perm.granted) {
      return CalendarTool.fail(
        toolCallId,
        perm.errorMessage ?? `Calendar permission denied: missing ${perm.missing.join(', ')}`
      );
    }

    const mgr = provider.getManager();
    if (!mgr) {
      return CalendarTool.fail(toolCallId, 'CalendarManager is unavailable (missing UIAbilityContext).');
    }

    try {
      switch (action) {
        case 'list_calendars': {
          const defaultCal = await mgr.getCalendar();
          const all = await CalendarTool.getAllCalendarsSafe(mgr);
          const list: SerializedCalendarInfo[] = [];
          for (let i = 0; i < all.length; i++) {
            list.push(CalendarTool.serializeCalendar(all[i], defaultCal.id));
          }
          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'list_calendars',
              count: list.length,
              calendars: list
            }, null, 2)
          );
        }

        case 'create_calendar': {
          const name = typeof args['name'] === 'string' ? (args['name'] as string).trim() : '';
          if (name.length === 0) {
            return CalendarTool.fail(toolCallId, 'Missing required argument: name');
          }
          const displayName = typeof args['display_name'] === 'string' && (args['display_name'] as string).trim().length > 0
            ? (args['display_name'] as string).trim()
            : name;
          const account: calendarManager.CalendarAccount = {
            name: name,
            type: CalendarTool.parseCalendarType(args['calendar_type'] ?? args['type']),
            displayName: displayName
          };
          const created = await mgr.createCalendar(account);
          if (args['enable_reminder'] !== undefined || args['color'] !== undefined) {
            const cfg: calendarManager.CalendarConfig = {};
            if (typeof args['enable_reminder'] === 'boolean') {
              cfg.enableReminder = args['enable_reminder'] as boolean;
            }
            if (typeof args['color'] === 'string' || typeof args['color'] === 'number') {
              cfg.color = args['color'] as (string | number);
            }
            await created.setConfig(cfg);
          }
          const defaultCal = await mgr.getCalendar();
          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'create_calendar',
              calendar: CalendarTool.serializeCalendar(created, defaultCal.id)
            }, null, 2)
          );
        }

        case 'update_calendar_config': {
          const target = await CalendarTool.resolveTargetCalendar(mgr, args);
          if (!target) {
            return CalendarTool.fail(toolCallId, 'Target calendar not found.');
          }
          const current = target.getConfig();
          const nextCfg: calendarManager.CalendarConfig = {
            enableReminder: typeof args['enable_reminder'] === 'boolean'
              ? (args['enable_reminder'] as boolean)
              : current.enableReminder,
            color: (typeof args['color'] === 'string' || typeof args['color'] === 'number')
              ? (args['color'] as (string | number))
              : current.color
          };
          await target.setConfig(nextCfg);
          const defaultCal = await mgr.getCalendar();
          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'update_calendar_config',
              calendar: CalendarTool.serializeCalendar(target, defaultCal.id)
            }, null, 2)
          );
        }

        case 'delete_calendar': {
          const hasSelector = args['calendar_id'] !== undefined ||
            (typeof args['calendar_name'] === 'string' && (args['calendar_name'] as string).trim().length > 0);
          if (!hasSelector) {
            return CalendarTool.fail(toolCallId, 'delete_calendar requires calendar_id or calendar_name.');
          }
          const target = await CalendarTool.resolveTargetCalendar(mgr, args);
          if (!target) {
            return CalendarTool.fail(toolCallId, 'Target calendar not found.');
          }
          const defaultCal = await mgr.getCalendar();
          if (target.id === defaultCal.id) {
            return CalendarTool.fail(toolCallId, 'Refusing to delete the default system calendar.');
          }
          const deletedInfo = CalendarTool.serializeCalendar(target, defaultCal.id);
          await mgr.deleteCalendar(target);
          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'delete_calendar',
              deleted: deletedInfo
            }, null, 2)
          );
        }

        case 'query_events': {
          const hasCalFilter = args['calendar_id'] !== undefined ||
            (typeof args['calendar_name'] === 'string' && (args['calendar_name'] as string).trim().length > 0);
          const calendars: CalendarHandle[] = [];
          if (hasCalFilter) {
            const target = await CalendarTool.resolveTargetCalendar(mgr, args);
            if (!target) {
              return CalendarTool.fail(toolCallId, 'Target calendar not found.');
            }
            calendars.push(target);
          } else {
            const all = await CalendarTool.getAllCalendarsSafe(mgr);
            for (let i = 0; i < all.length; i++) {
              calendars.push(all[i]);
            }
          }

          const idsFilter = CalendarTool.parseNumberArray(args['event_ids'] ?? args['ids']);
          const startMs = parseCalendarTimestamp(args['start_time']);
          const endMs = parseCalendarTimestamp(args['end_time']);
          if ((args['start_time'] !== undefined && startMs === null) ||
            (args['end_time'] !== undefined && endMs === null)) {
            return CalendarTool.fail(toolCallId, 'Invalid start_time or end_time format.');
          }
          if (startMs !== null && endMs !== null && endMs < startMs) {
            return CalendarTool.fail(toolCallId, 'Invalid query range: end_time must be >= start_time.');
          }

          const titleQuery = typeof args['title'] === 'string' ? (args['title'] as string).trim() : '';
          const expandRecurring = args['expand_recurring'] !== false;
          const results: SerializedEventInfo[] = [];

          for (let i = 0; i < calendars.length; i++) {
            const cal = calendars[i];
            let events: calendarManager.Event[] = [];
            if (startMs !== null && endMs !== null) {
              if (expandRecurring) {
                try {
                  events = await cal.queryEventInstances(startMs, endMs, idsFilter);
                } catch (_instErr) {
                  events = await cal.getEvents(provider.filterByTime(startMs, endMs));
                }
              } else {
                events = await cal.getEvents(provider.filterByTime(startMs, endMs));
              }
            } else if (idsFilter && idsFilter.length > 0) {
              events = await cal.getEvents(provider.filterById(idsFilter));
            } else if (titleQuery.length > 0) {
              events = await cal.getEvents(provider.filterByTitle(titleQuery));
            } else {
              events = await cal.getEvents();
            }

            const titleLower = titleQuery.toLowerCase();
            for (let j = 0; j < events.length; j++) {
              const ev = events[j];
              if (titleLower.length > 0) {
                const evTitle = (ev.title ?? '').toLowerCase();
                if (!evTitle.includes(titleLower)) {
                  continue;
                }
              }
              if (idsFilter && idsFilter.length > 0 && ev.id !== undefined && !idsFilter.includes(ev.id)) {
                continue;
              }
              if (startMs !== null && endMs === null && ev.endTime < startMs) {
                continue;
              }
              if (endMs !== null && startMs === null && ev.startTime > endMs) {
                continue;
              }
              results.push(CalendarTool.serializeEvent(ev, cal));
            }
          }

          results.sort((a: SerializedEventInfo, b: SerializedEventInfo) => {
            const ta = a.instanceStartTime ?? a.startTime;
            const tb = b.instanceStartTime ?? b.startTime;
            return ta - tb;
          });

          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'query_events',
              count: results.length,
              note: 'READ_CALENDAR returns events belonging to this app (default calendar & app-created calendars).',
              events: results
            }, null, 2)
          );
        }

        case 'add_event': {
          const target = await CalendarTool.resolveTargetCalendar(mgr, args);
          if (!target) {
            return CalendarTool.fail(toolCallId, 'Target calendar not found.');
          }
          const built = CalendarTool.buildNewEvent(args);
          if (typeof built === 'string') {
            return CalendarTool.fail(toolCallId, built);
          }
          const eventId = await target.addEvent(built);
          built.id = eventId;
          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'add_event',
              eventId: eventId,
              event: CalendarTool.serializeEvent(built, target)
            }, null, 2)
          );
        }

        case 'add_events': {
          const rawList = args['events'];
          if (!Array.isArray(rawList) || (rawList as Object[]).length === 0) {
            return CalendarTool.fail(toolCallId, 'Missing or empty required argument: events');
          }
          const target = await CalendarTool.resolveTargetCalendar(mgr, args);
          if (!target) {
            return CalendarTool.fail(toolCallId, 'Target calendar not found.');
          }
          const items = rawList as Object[];
          const builtEvents: calendarManager.Event[] = [];
          for (let i = 0; i < items.length; i++) {
            const item = items[i];
            if (!item || typeof item !== 'object') {
              return CalendarTool.fail(toolCallId, `events[${i}] must be an object.`);
            }
            const built = CalendarTool.buildNewEvent(item as Record<string, Object>);
            if (typeof built === 'string') {
              return CalendarTool.fail(toolCallId, `events[${i}]: ${built}`);
            }
            builtEvents.push(built);
          }
          await target.addEvents(builtEvents);
          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'add_events',
              calendarId: target.id,
              addedCount: builtEvents.length
            }, null, 2)
          );
        }

        case 'update_event': {
          const rawEventId = args['event_id'] ?? args['id'];
          const eventId = Number(rawEventId);
          if (rawEventId === undefined || rawEventId === null || !Number.isFinite(eventId)) {
            return CalendarTool.fail(toolCallId, 'Missing or invalid required argument: event_id');
          }
          const resolved = await CalendarTool.findEventById(provider, mgr, Math.round(eventId), args);
          if (!resolved) {
            return CalendarTool.fail(toolCallId, `Event not found: event_id=${eventId}`);
          }
          const existing = resolved.event;

          let nextStart = existing.startTime;
          if (args['start_time'] !== undefined) {
            const parsedStart = parseCalendarTimestamp(args['start_time']);
            if (parsedStart === null) {
              return CalendarTool.fail(toolCallId, 'Invalid start_time format.');
            }
            nextStart = parsedStart;
          }
          let nextEnd = existing.endTime;
          if (args['end_time'] !== undefined) {
            const parsedEnd = parseCalendarTimestamp(args['end_time']);
            if (parsedEnd === null) {
              return CalendarTool.fail(toolCallId, 'Invalid end_time format.');
            }
            nextEnd = parsedEnd;
          }
          if (nextEnd < nextStart) {
            return CalendarTool.fail(
              toolCallId,
              `Invalid time range: end_time (${formatLocalIso(nextEnd)}) must be >= start_time (${formatLocalIso(nextStart)}).`
            );
          }

          const merged: calendarManager.Event = {
            id: existing.id ?? Math.round(eventId),
            type: CalendarTool.parseEventType(args['event_type'] ?? args['type'], existing.type),
            title: typeof args['title'] === 'string' ? (args['title'] as string).trim() : existing.title,
            startTime: nextStart,
            endTime: nextEnd,
            isAllDay: typeof args['is_all_day'] === 'boolean' ? (args['is_all_day'] as boolean) : existing.isAllDay,
            timeZone: typeof args['time_zone'] === 'string' && (args['time_zone'] as string).trim().length > 0
              ? (args['time_zone'] as string).trim()
              : (existing.timeZone ?? 'Asia/Shanghai'),
            description: typeof args['description'] === 'string' ? (args['description'] as string) : existing.description,
            location: args['location'] !== undefined ? CalendarTool.parseLocation(args['location']) : existing.location,
            reminderTime: (args['reminder_minutes'] !== undefined || args['reminderTime'] !== undefined)
              ? CalendarTool.parseNumberArray(args['reminder_minutes'] ?? args['reminderTime'])
              : existing.reminderTime,
            attendee: (args['attendees'] !== undefined || args['attendee'] !== undefined)
              ? CalendarTool.parseAttendees(args['attendees'] ?? args['attendee'])
              : existing.attendee,
            recurrenceRule: (args['recurrence'] !== undefined || args['recurrenceRule'] !== undefined)
              ? CalendarTool.parseRecurrence(args['recurrence'] ?? args['recurrenceRule'])
              : existing.recurrenceRule,
            isLunar: typeof args['is_lunar'] === 'boolean' ? (args['is_lunar'] as boolean) : existing.isLunar,
            identifier: typeof args['identifier'] === 'string' ? (args['identifier'] as string) : existing.identifier
          };

          await resolved.calendar.updateEvent(merged);
          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'update_event',
              event: CalendarTool.serializeEvent(merged, resolved.calendar)
            }, null, 2)
          );
        }

        case 'delete_event': {
          const batchIds = CalendarTool.parseNumberArray(args['event_ids'] ?? args['ids']);
          const rawSingleId = args['event_id'] ?? args['id'];
          const singleId = (rawSingleId !== undefined && rawSingleId !== null) ? Number(rawSingleId) : NaN;

          if ((!batchIds || batchIds.length === 0) && !Number.isFinite(singleId)) {
            return CalendarTool.fail(toolCallId, 'delete_event requires event_id or non-empty event_ids array.');
          }

          if (batchIds && batchIds.length > 0) {
            const hasCalFilter = args['calendar_id'] !== undefined ||
              (typeof args['calendar_name'] === 'string' && (args['calendar_name'] as string).trim().length > 0);
            if (hasCalFilter) {
              const target = await CalendarTool.resolveTargetCalendar(mgr, args);
              if (!target) {
                return CalendarTool.fail(toolCallId, 'Target calendar not found.');
              }
              await target.deleteEvents(batchIds);
              return CalendarTool.ok(
                toolCallId,
                JSON.stringify({
                  ok: true,
                  action: 'delete_event',
                  calendarId: target.id,
                  deletedIds: batchIds
                }, null, 2)
              );
            }

            // Group IDs by their owning calendars across all visible calendars
            const deletedIds: number[] = [];
            const notFoundIds: number[] = [];
            const groupedByCal = new Map<number, number[]>();
            const calMap = new Map<number, CalendarHandle>();
            for (let i = 0; i < batchIds.length; i++) {
              const id = batchIds[i];
              const found = await CalendarTool.findEventById(provider, mgr, id, {});
              if (found) {
                calMap.set(found.calendar.id, found.calendar);
                const list = groupedByCal.get(found.calendar.id) ?? [];
                list.push(id);
                groupedByCal.set(found.calendar.id, list);
              } else {
                notFoundIds.push(id);
              }
            }
            const calIds = Array.from(groupedByCal.keys());
            for (let i = 0; i < calIds.length; i++) {
              const calId = calIds[i];
              const cal = calMap.get(calId);
              const idsForCal = groupedByCal.get(calId) ?? [];
              if (cal && idsForCal.length > 0) {
                await cal.deleteEvents(idsForCal);
                for (let j = 0; j < idsForCal.length; j++) {
                  deletedIds.push(idsForCal[j]);
                }
              }
            }
            return CalendarTool.ok(
              toolCallId,
              JSON.stringify({
                ok: true,
                action: 'delete_event',
                deletedIds: deletedIds,
                notFoundIds: notFoundIds
              }, null, 2)
            );
          }

          const targetId = Math.round(singleId);
          const resolved = await CalendarTool.findEventById(provider, mgr, targetId, args);
          if (!resolved) {
            return CalendarTool.fail(toolCallId, `Event not found: event_id=${targetId}`);
          }
          await resolved.calendar.deleteEvent(targetId);
          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'delete_event',
              calendarId: resolved.calendar.id,
              deletedId: targetId,
              title: resolved.event.title ?? ''
            }, null, 2)
          );
        }

        case 'edit_event_ui': {
          const built = CalendarTool.buildNewEvent(args);
          if (typeof built === 'string') {
            return CalendarTool.fail(toolCallId, built);
          }
          const createdId = await mgr.editEvent(built);
          return CalendarTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'edit_event_ui',
              eventId: createdId,
              title: built.title ?? ''
            }, null, 2)
          );
        }

        default:
          return CalendarTool.fail(
            toolCallId,
            `Unsupported calendar action: "${action}". Valid actions: list_calendars, create_calendar, update_calendar_config, delete_calendar, query_events, add_event, add_events, update_event, delete_event, edit_event_ui.`
          );
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'CalendarTool error: %{public}s', `${err}`);
      return CalendarTool.fail(toolCallId, CalendarTool.formatError(action, err as Object));
    }
  }
}
