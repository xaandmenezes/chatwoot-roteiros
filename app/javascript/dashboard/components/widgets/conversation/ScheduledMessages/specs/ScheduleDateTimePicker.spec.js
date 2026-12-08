import { mount } from '@vue/test-utils';
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import ScheduleDateTimePicker from '../ScheduleDateTimePicker.vue';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: key => key,
    locale: { value: 'pt_BR' },
  }),
}));

describe('ScheduleDateTimePicker', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    // 2026-12-08 12:10 in America/Sao_Paulo (-03:00)
    vi.setSystemTime(new Date('2026-12-08T15:10:00.000Z'));
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('opens popover, disables past days and past time slots for today, and emits selected date and 15-min slot', async () => {
    const wrapper = mount(ScheduleDateTimePicker, {
      props: {
        modelValue: '2026-12-08T14:30',
        timezone: 'America/Sao_Paulo',
        triggerTestId: 'scheduled-at-input',
      },
    });

    expect(wrapper.get('[data-test="scheduled-at-input"]').text()).toContain(
      '08/12/2026'
    );
    expect(wrapper.get('[data-test="scheduled-at-input"]').text()).toContain(
      '14:30'
    );

    await wrapper.get('[data-test="scheduled-at-input"]').trigger('click');
    expect(wrapper.find('[data-test="schedule-picker-popover"]').exists()).toBe(
      true
    );

    // Past day (Dec 7) and past time slot today (12:00) are disabled
    expect(
      wrapper
        .get('[data-test="calendar-day-2026-12-07"]')
        .attributes('disabled')
    ).toBeDefined();
    expect(
      wrapper.get('[data-test="time-slot-12:00"]').attributes('disabled')
    ).toBeDefined();

    // Selecting Dec 9 emits updated date keeping time
    await wrapper.get('[data-test="calendar-day-2026-12-09"]').trigger('click');
    expect(wrapper.emitted('update:modelValue')[0]).toEqual([
      '2026-12-09T14:30',
    ]);

    // Update prop as v-model parent would and select 15:15 slot
    await wrapper.setProps({ modelValue: '2026-12-09T14:30' });
    await wrapper.get('[data-test="time-slot-15:15"]').trigger('click');
    expect(wrapper.emitted('update:modelValue')[1]).toEqual([
      '2026-12-09T15:15',
    ]);

    // Typing exact minute (4 digits auto-formats to HH:MM)
    await wrapper.get('[data-test="schedule-time-input"]').setValue('1051');
    expect(wrapper.emitted('update:modelValue')[2]).toEqual([
      '2026-12-09T10:51',
    ]);

    await wrapper.get('[data-test="schedule-picker-apply"]').trigger('click');
    expect(wrapper.find('[data-test="schedule-picker-popover"]').exists()).toBe(
      false
    );
  });

  it('supports date-only mode for recurrence end date and closes on day selection', async () => {
    const wrapper = mount(ScheduleDateTimePicker, {
      props: {
        modelValue: '',
        mode: 'date',
        timezone: 'America/Sao_Paulo',
        triggerTestId: 'recurrence-end-date',
      },
    });

    await wrapper.get('[data-test="recurrence-end-date"]').trigger('click');
    expect(wrapper.find('[data-test="schedule-time-slots"]').exists()).toBe(
      false
    );

    await wrapper.get('[data-test="calendar-next-month"]').trigger('click');
    await wrapper.get('[data-test="calendar-day-2027-01-15"]').trigger('click');

    expect(wrapper.emitted('update:modelValue')[0]).toEqual(['2027-01-15']);
    expect(wrapper.find('[data-test="schedule-picker-popover"]').exists()).toBe(
      false
    );
  });
});
