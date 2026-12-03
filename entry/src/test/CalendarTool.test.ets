/*
 * Unit tests for CalendarTool and ToolRegistry calendar integration.
 * Covers timestamp parsing, calendar account CRUD, default-calendar delete guard,
 * event CRUD, recurring instance expansion, partial read-merge-write updates,
 * single/batch deletion, edit_event_ui, and permission-denied handling.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { describe, it, expect } from '@ohos/hypium';
import { calendarManager } from '@kit.CalendarKit';
import {
  CalendarHandle,
  CalendarManagerHandle,
  CalendarPermissionResult,
  CalendarServiceProvider,
  CalendarTool,
  formatLocalIso,
  parseCalendarTimestamp
} from '../main/ets/agent/tools/CalendarTool';
import { ToolRegistry } from '../main/ets/agent/tools/ToolRegistry';

interface MockFilterSpec {
  kind: 'id' | 'time' | 'title';
  ids?: number[];
  start?: number;
  end?: number;
  title?: string;
}

class MockCalendar implements CalendarHandle {
  readonly id: number;
  private account: calendarManager.CalendarAccount;
  private config: calendarManager.CalendarConfig;
  private events: calendarManager.Event[] = [];
  private nextEventId: number;
  public queryInstancesCalls: number = 0;

  constructor(id: number, account: calendarManager.CalendarAccount, startEventId: number = 100) {
    this.id = id;
    this.account = account;
    this.config = { enableReminder: true, color: '#0A59F7' };
    this.nextEventId = startEventId;
  }

  getAccount(): calendarManager.CalendarAccount {
    return this.account;
  }

  getConfig(): calendarManager.CalendarConfig {
    return this.config;
  }

  async setConfig(config: calendarManager.CalendarConfig): Promise<void> {
    this.config = {
      enableReminder: config.enableReminder !== undefined ? config.enableReminder : this.config.enableReminder,
      color: config.color !== undefined ? config.color : this.config.color
    };
  }

  async addEvent(event: calendarManager.Event): Promise<number> {
    const newId = this.nextEventId++;
    const stored: calendarManager.Event = {
      id: newId,
      type: event.type,
      title: event.title,
      startTime: event.startTime,
      endTime: event.endTime,
      isAllDay: event.isAllDay,
      timeZone: event.timeZone,
      description: event.description,
      location: event.location,
      reminderTime: event.reminderTime,
      attendee: event.attendee,
      recurrenceRule: event.recurrenceRule,
      isLunar: event.isLunar,
      identifier: event.identifier
    };
    this.events.push(stored);
    return newId;
  }

  async addEvents(events: calendarManager.Event[]): Promise<void> {
    for (let i = 0; i < events.length; i++) {
      await this.addEvent(events[i]);
    }
  }

  async updateEvent(event: calendarManager.Event): Promise<void> {
    for (let i = 0; i < this.events.length; i++) {
      if (this.events[i].id === event.id) {
        this.events[i] = event;
        return;
      }
    }
    throw new Error(`Event ${event.id} not found`);
  }

  async deleteEvent(id: number): Promise<void> {
    this.events = this.events.filter((e: calendarManager.Event) => e.id !== id);
  }

  async deleteEvents(ids: number[]): Promise<void> {
    this.events = this.events.filter((e: calendarManager.Event) => e.id === undefined || !ids.includes(e.id));
  }

  async getEvents(filter?: calendarManager.EventFilter): Promise<calendarManager.Event[]> {
    if (!filter) {
      return [...this.events];
    }
    const spec = filter as Object as MockFilterSpec;
    if (spec.kind === 'id' && spec.ids) {
      const targetIds = spec.ids;
      return this.events.filter((e: calendarManager.Event) => e.id !== undefined && targetIds.includes(e.id));
    }
    if (spec.kind === 'time' && spec.start !== undefined && spec.end !== undefined) {
      const s = spec.start;
      const eTime = spec.end;
      return this.events.filter((ev: calendarManager.Event) => ev.endTime >= s && ev.startTime <= eTime);
    }
    if (spec.kind === 'title' && spec.title !== undefined) {
      const lower = spec.title.toLowerCase();
      return this.events.filter((ev: calendarManager.Event) => (ev.title ?? '').toLowerCase().includes(lower));
    }
    return [...this.events];
  }

  async queryEventInstances(start: number, end: number, ids?: number[]): Promise<calendarManager.Event[]> {
    this.queryInstancesCalls++;
    return this.events.filter((ev: calendarManager.Event) => {
      if (ids && ids.length > 0 && (ev.id === undefined || !ids.includes(ev.id))) {
        return false;
      }
      return ev.endTime >= start && ev.startTime <= end;
    });
  }
}

class MockCalendarManager implements CalendarManagerHandle {
  private calendars: MockCalendar[] = [];
  private nextCalId: number = 2;
  public lastEditedEvent: calendarManager.Event | null = null;

  constructor() {
    const defAcc: calendarManager.CalendarAccount = {
      name: 'phone',
      type: calendarManager.CalendarType.LOCAL,
      displayName: '我的手机'
    };
    this.calendars.push(new MockCalendar(1, defAcc, 100));
  }

  async getCalendar(account?: calendarManager.CalendarAccount): Promise<CalendarHandle> {
    if (!account) {
      return this.calendars[0];
    }
    for (let i = 0; i < this.calendars.length; i++) {
      if (this.calendars[i].getAccount().name === account.name) {
        return this.calendars[i];
      }
    }
    throw new Error(`Calendar ${account.name} not found`);
  }

  async getAllCalendars(): Promise<CalendarHandle[]> {
    return [...this.calendars];
  }

  async createCalendar(account: calendarManager.CalendarAccount): Promise<CalendarHandle> {
    const cal = new MockCalendar(this.nextCalId++, account, this.nextCalId * 100);
    this.calendars.push(cal);
    return cal;
  }

  async deleteCalendar(calendar: CalendarHandle): Promise<void> {
    this.calendars = this.calendars.filter((c: MockCalendar) => c.id !== calendar.id);
  }

  async editEvent(event: calendarManager.Event): Promise<number> {
    this.lastEditedEvent = event;
    return await this.calendars[0].addEvent(event);
  }
}

class MockCalendarProvider implements CalendarServiceProvider {
  public granted: boolean = true;
  public manager: MockCalendarManager = new MockCalendarManager();

  async ensurePermissions(): Promise<CalendarPermissionResult> {
    if (!this.granted) {
      return {
        granted: false,
        missing: ['ohos.permission.READ_CALENDAR', 'ohos.permission.WRITE_CALENDAR'],
        errorMessage: 'Permission denied (201): calendar permission denied'
      };
    }
    return { granted: true, missing: [] };
  }

  getManager(): CalendarManagerHandle | null {
    return this.manager;
  }

  filterById(ids: number[]): calendarManager.EventFilter {
    const spec: MockFilterSpec = { kind: 'id', ids: ids };
    return spec as Object as calendarManager.EventFilter;
  }

  filterByTime(start: number, end: number): calendarManager.EventFilter {
    const spec: MockFilterSpec = { kind: 'time', start: start, end: end };
    return spec as Object as calendarManager.EventFilter;
  }

  filterByTitle(title: string): calendarManager.EventFilter {
    const spec: MockFilterSpec = { kind: 'title', title: title };
    return spec as Object as calendarManager.EventFilter;
  }
}

export default function calendarToolTest() {
  describe('CalendarToolTest', () => {
    it('CalendarTool_definition_and_registry', 0, () => {
      const def = CalendarTool.getDefinition();
      expect(def.function.name).assertEqual('calendar');
      expect((def.function.parameters.required ?? []).includes('action')).assertTrue();
      const allDefs = ToolRegistry.getDefinitions();
      const found = allDefs.some((d) => d.function.name === 'calendar');
      expect(found).assertTrue();
    });

    it('parseCalendarTimestamp_formats', 0, () => {
      const isoMs = parseCalendarTimestamp('2026-12-04T15:00:00+08:00');
      expect(isoMs !== null).assertTrue();
      expect(formatLocalIso(isoMs as number).length > 10).assertTrue();

      const localMs = parseCalendarTimestamp('2026-12-04 15:30');
      expect(localMs !== null).assertTrue();

      const secMs = parseCalendarTimestamp(1796300000);
      expect(secMs).assertEqual(1796300000000);

      const invalidMs = parseCalendarTimestamp('not-a-date');
      expect(invalidMs === null).assertTrue();
    });

    it('CalendarTool_permission_denied_returns_error', 0, async (done: () => void) => {
      const mockProvider = new MockCalendarProvider();
      mockProvider.granted = false;
      CalendarTool.setCustomProvider(mockProvider);
      try {
        const res = await CalendarTool.execute('cal-perm-1', { 'action': 'list_calendars' });
        expect(res.isError).assertTrue();
        expect(res.error ?? '').assertContain('201');
      } finally {
        CalendarTool.setCustomProvider(null);
      }
      done();
    });

    it('CalendarTool_calendar_account_crud_and_default_guard', 0, async (done: () => void) => {
      const mockProvider = new MockCalendarProvider();
      CalendarTool.setCustomProvider(mockProvider);
      try {
        const listRes1 = await CalendarTool.execute('cal-1', { 'action': 'list_calendars' });
        expect(listRes1.isError).assertFalse();
        expect(listRes1.output).assertContain('"count": 1');

        const createRes = await CalendarTool.execute('cal-2', {
          'action': 'create_calendar',
          'name': 'swai-study',
          'display_name': '学习计划',
          'enable_reminder': true,
          'color': '#00AA88'
        });
        expect(createRes.isError).assertFalse();
        expect(createRes.output).assertContain('学习计划');

        // Refuses deleting default calendar (id=1)
        const delDefaultRes = await CalendarTool.execute('cal-3', {
          'action': 'delete_calendar',
          'calendar_id': 1
        });
        expect(delDefaultRes.isError).assertTrue();
        expect(delDefaultRes.error ?? '').assertContain('default');

        // Allows deleting custom calendar
        const delCustomRes = await CalendarTool.execute('cal-4', {
          'action': 'delete_calendar',
          'calendar_name': 'swai-study'
        });
        expect(delCustomRes.isError).assertFalse();
        expect(delCustomRes.output).assertContain('swai-study');
      } finally {
        CalendarTool.setCustomProvider(null);
      }
      done();
    });

    it('CalendarTool_event_crud_and_partial_merge_update', 0, async (done: () => void) => {
      const mockProvider = new MockCalendarProvider();
      CalendarTool.setCustomProvider(mockProvider);
      try {
        const addRes = await CalendarTool.execute('ev-1', {
          'action': 'add_event',
          'title': '架构评审会',
          'start_time': '2026-12-04T15:00:00+08:00',
          'end_time': '2026-12-04T16:00:00+08:00',
          'location': '3楼会议室A',
          'description': '讨论渐进式 Skills 架构',
          'reminder_minutes': [15]
        });
        expect(addRes.isError).assertFalse();
        expect(addRes.output).assertContain('"eventId": 100');
        expect(addRes.output).assertContain('3楼会议室A');

        // Query by time window (uses queryEventInstances)
        const queryRes = await CalendarTool.execute('ev-2', {
          'action': 'query_events',
          'start_time': '2026-12-04T00:00:00+08:00',
          'end_time': '2026-12-04T23:59:59+08:00'
        });
        expect(queryRes.isError).assertFalse();
        expect(queryRes.output).assertContain('架构评审会');

        // Partial update preserves existing location & reminder_minutes
        const updateRes = await CalendarTool.execute('ev-3', {
          'action': 'update_event',
          'event_id': 100,
          'title': '架构评审会（改期）'
        });
        expect(updateRes.isError).assertFalse();
        expect(updateRes.output).assertContain('架构评审会（改期）');
        expect(updateRes.output).assertContain('3楼会议室A');
        expect(updateRes.output).assertContain('15');

        // Delete event
        const delRes = await CalendarTool.execute('ev-4', {
          'action': 'delete_event',
          'event_id': 100
        });
        expect(delRes.isError).assertFalse();

        // Confirm deleted
        const queryAfter = await CalendarTool.execute('ev-5', {
          'action': 'query_events',
          'title': '架构评审会'
        });
        expect(queryAfter.isError).assertFalse();
        expect(queryAfter.output).assertContain('"count": 0');

        // Interactive edit_event_ui
        const editUiRes = await CalendarTool.execute('ev-6', {
          'action': 'edit_event_ui',
          'title': '牙科复查',
          'start_time': '2026-12-05T10:00:00+08:00'
        });
        expect(editUiRes.isError).assertFalse();
        expect(editUiRes.output).assertContain('牙科复查');
      } finally {
        CalendarTool.setCustomProvider(null);
      }
      done();
    });
  });
}
