import { mount } from '@vue/test-utils';
import LockToSingleConversationPreview from '../LockToSingleConversationPreview.vue';

const mountComponent = (props = {}) =>
  mount(LockToSingleConversationPreview, {
    props,
  });

describe('LockToSingleConversationPreview', () => {
  it('enforces reopen mode and blocks switching to create new conversations', async () => {
    const wrapper = mountComponent({
      lockToSingleConversation: false,
      enforced: true,
    });

    const disabledRadio = wrapper.find('input#disabled');
    const enabledRadio = wrapper.find('input#enabled');

    expect(disabledRadio.attributes('disabled')).toBeDefined();
    expect(disabledRadio.element.checked).toBe(false);
    expect(enabledRadio.element.checked).toBe(true);
    expect(wrapper.text()).toContain(
      'INBOX_MGMT.EDIT.LOCK_TO_SINGLE_CONVERSATION.ENFORCED_BADGE'
    );
    expect(wrapper.text()).toContain(
      'INBOX_MGMT.EDIT.LOCK_TO_SINGLE_CONVERSATION.DISABLED_BADGE'
    );

    await disabledRadio.trigger('change');
    expect(wrapper.emitted('update')).toBeFalsy();
  });

  it('allows toggling when enforced is false', async () => {
    const wrapper = mountComponent({
      lockToSingleConversation: true,
      enforced: false,
    });

    const disabledRadio = wrapper.find('input#disabled');
    expect(disabledRadio.attributes('disabled')).toBeUndefined();

    await disabledRadio.trigger('change');
    expect(wrapper.emitted('update')).toEqual([[false]]);
  });
});
