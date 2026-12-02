import { describe, it, expect, vi } from 'vitest';
import { mount } from '@vue/test-utils';
import PollCard from '../PollCard.vue';

const mountPollCard = (poll, listeners = {}) =>
  mount(PollCard, {
    props: { poll, ...listeners },
    global: {
      stubs: {
        Icon: true,
      },
    },
  });

describe('PollCard.vue', () => {
  it('renders poll options and emits vote when an option is selected', async () => {
    const onVote = vi.fn();
    const wrapper = mountPollCard(
      {
        id: 42,
        question: 'Best launch day?',
        allow_multiple: false,
        allow_revote: true,
        public_results: true,
        total_votes: 2,
        user_voted_option_ids: [],
        options: [
          {
            id: 1,
            text: 'Monday',
            votes_count: 1,
            voters: [{ id: 1, name: 'Ana' }],
          },
          {
            id: 2,
            text: 'Tuesday',
            votes_count: 1,
            voters: [{ id: 2, name: 'Bob' }],
          },
        ],
      },
      { onVote }
    );

    expect(wrapper.text()).toContain('Best launch day?');
    expect(wrapper.text()).toContain('Monday');
    expect(wrapper.text()).toContain('Tuesday');
    expect(wrapper.find('[data-testid="poll-withdraw-button"]').exists()).toBe(
      false
    );

    await wrapper.find('[data-testid="poll-option-2"]').trigger('click');
    await wrapper.find('[data-testid="poll-vote-button"]').trigger('click');

    expect(onVote).toHaveBeenCalledWith({ pollId: 42, optionIds: [2] });
  });

  it('shows withdraw vote button when user has already voted and emits withdraw', async () => {
    const onWithdraw = vi.fn();
    const wrapper = mountPollCard(
      {
        id: 42,
        question: 'Best launch day?',
        allow_multiple: false,
        allow_revote: true,
        public_results: false,
        total_votes: 1,
        user_voted_option_ids: [1],
        options: [
          { id: 1, text: 'Monday', votes_count: 1, voted_by_me: true },
          { id: 2, text: 'Tuesday', votes_count: 0, voted_by_me: false },
        ],
      },
      { onWithdraw }
    );

    const withdrawButton = wrapper.find('[data-testid="poll-withdraw-button"]');
    expect(withdrawButton.exists()).toBe(true);

    await withdrawButton.trigger('click');
    expect(onWithdraw).toHaveBeenCalledWith({ pollId: 42 });
  });
});
