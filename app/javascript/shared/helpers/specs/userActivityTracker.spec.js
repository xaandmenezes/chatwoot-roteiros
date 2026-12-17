import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import UserActivityTracker from '../userActivityTracker';

describe('UserActivityTracker', () => {
  let tracker;

  beforeEach(() => {
    window.localStorage.clear();
    tracker = new UserActivityTracker({
      storageKey: 'test_cw_activity',
      initialTimestamp: 1_700_000_000_000,
    });
  });

  afterEach(() => {
    tracker.stop();
    vi.restoreAllMocks();
  });

  it('tracks idle seconds from last recorded user interaction', () => {
    const start = 1_700_000_000_000;
    tracker.recordActivity(true, start);

    expect(tracker.idleSeconds(start + 30_000)).toBe(30);
    expect(tracker.idleSeconds(start + 3_600_000)).toBe(3600);
  });

  it('syncs fresher activity timestamps from other browser tabs via localStorage', () => {
    const start = 1_700_000_000_000;
    tracker.recordActivity(true, start);
    window.localStorage.setItem('test_cw_activity', String(start + 3_500_000));

    expect(tracker.idleSeconds(start + 3_600_000)).toBe(100);
  });

  it('resets idle timer when user interacts after throttle window', () => {
    const start = 1_700_000_000_000;
    tracker.recordActivity(true, start);
    tracker.recordActivity(false, start + 20_000);

    expect(tracker.idleSeconds(start + 25_000)).toBe(5);
  });
});
