const ACTIVITY_STORAGE_KEY = 'cw_last_user_activity_at';
const THROTTLE_MS = 15000;
const ACTIVITY_EVENTS = [
  'pointerdown',
  'keydown',
  'mousemove',
  'touchstart',
  'scroll',
];

class UserActivityTracker {
  constructor({
    storageKey = ACTIVITY_STORAGE_KEY,
    initialTimestamp = Date.now(),
  } = {}) {
    this.storageKey = storageKey;
    this.lastActivityAt = initialTimestamp;
    this.lastRecordedAt = 0;
    this.boundOnActivity = this.onActivity.bind(this);
    this.boundOnStorage = this.onStorage.bind(this);
    this.attached = false;
  }

  start() {
    if (this.attached || typeof window === 'undefined') return;

    this.attached = true;
    this.recordActivity(true);
    ACTIVITY_EVENTS.forEach(eventName => {
      window.addEventListener(eventName, this.boundOnActivity, {
        passive: true,
      });
    });
    window.addEventListener('storage', this.boundOnStorage);
  }

  stop() {
    if (!this.attached || typeof window === 'undefined') return;

    this.attached = false;
    ACTIVITY_EVENTS.forEach(eventName => {
      window.removeEventListener(eventName, this.boundOnActivity);
    });
    window.removeEventListener('storage', this.boundOnStorage);
  }

  onActivity() {
    this.recordActivity(false);
  }

  onStorage(event) {
    if (event.key !== this.storageKey || !event.newValue) return;

    const parsed = Number(event.newValue);
    if (Number.isFinite(parsed) && parsed > this.lastActivityAt) {
      this.lastActivityAt = parsed;
    }
  }

  recordActivity(force = false, now = Date.now()) {
    if (!force && now - this.lastRecordedAt < THROTTLE_MS) return;

    this.lastActivityAt = Math.max(this.lastActivityAt, now);
    this.lastRecordedAt = now;
    this.writeStorage(this.lastActivityAt);
  }

  readLastActivityAt() {
    const stored = this.readStorage();
    if (stored && stored > this.lastActivityAt) {
      this.lastActivityAt = stored;
    }
    return this.lastActivityAt;
  }

  idleSeconds(now = Date.now()) {
    const diffMs = Math.max(0, now - this.readLastActivityAt());
    return Math.floor(diffMs / 1000);
  }

  readStorage() {
    try {
      const raw = window.localStorage?.getItem(this.storageKey);
      const parsed = Number(raw);
      return Number.isFinite(parsed) && parsed > 0 ? parsed : null;
    } catch {
      return null;
    }
  }

  writeStorage(timestamp) {
    try {
      window.localStorage?.setItem(this.storageKey, String(timestamp));
    } catch {
      // Ignore storage quota or private mode restrictions
    }
  }
}

export default UserActivityTracker;
