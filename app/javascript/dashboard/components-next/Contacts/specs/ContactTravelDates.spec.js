import { mount } from '@vue/test-utils';
import { withFullI18n } from 'test-i18n';
import ContactTravelDates from '../ContactTravelDates.vue';

const i18n = withFullI18n('pt_BR');

const mountComponent = (props = {}) =>
  mount(ContactTravelDates, {
    props: {
      customAttributes: {},
      ...props,
    },
  });

describe('ContactTravelDates', () => {
  afterEach(() => {
    i18n.global.locale.value = 'pt_BR';
  });

  it('renders panel variant with full range and accessible tooltip in pt_BR', () => {
    const wrapper = mountComponent({
      customAttributes: {
        data_de_chegada: '2026-12-24T03:00:00.000Z',
        fim_da_viagem: '2026-12-31T03:00:00.000Z',
      },
    });

    const badge = wrapper.find('[data-testid="contact-travel-dates"]');
    expect(badge.exists()).toBe(true);
    expect(badge.text()).toBe('Viagem: 24/12/2026 – 31/12/2026');
    expect(badge.attributes('aria-label')).toBe(
      'Data de Chegada: 24/12/2026 • Fim da Viagem: 31/12/2026'
    );
  });

  it('renders arrival-only and departure-only in panel variant', () => {
    const arrivalWrapper = mountComponent({
      customAttributes: {
        data_de_chegada: '2026-12-24T00:00:00.000Z',
      },
    });
    expect(arrivalWrapper.text()).toBe('Chegada: 24/12/2026');

    const departureWrapper = mountComponent({
      customAttributes: {
        fim_da_viagem: '2026-12-31',
      },
    });
    expect(departureWrapper.text()).toBe('Saída: 31/12/2026');
  });

  it('renders compact header variant for current year and other years', () => {
    const currentYear = new Date().getFullYear();
    const currentYearWrapper = mountComponent({
      variant: 'header',
      customAttributes: {
        data_de_chegada: `${currentYear}-05-10T03:00:00.000Z`,
        fim_da_viagem: `${currentYear}-05-17T03:00:00.000Z`,
      },
    });

    expect(currentYearWrapper.text()).toBe('10/05 – 17/05');

    const nextYear = currentYear + 1;
    const shortNextYear = String(nextYear).slice(-2);
    const arrivalOnlyWrapper = mountComponent({
      variant: 'header',
      customAttributes: {
        data_de_chegada: `${nextYear}-01-08T00:00:00.000Z`,
      },
    });

    expect(arrivalOnlyWrapper.text()).toBe(`Cheg. 08/01/${shortNextYear}`);

    const departureOnlyWrapper = mountComponent({
      variant: 'header',
      customAttributes: {
        fim_da_viagem: `${nextYear}-01-15T00:00:00.000Z`,
      },
    });

    expect(departureOnlyWrapper.text()).toBe(`Saída 15/01/${shortNextYear}`);
  });

  it('renders English translations when locale is en', () => {
    i18n.global.locale.value = 'en';

    const wrapper = mountComponent({
      customAttributes: {
        data_de_chegada: '2026-12-24T00:00:00.000Z',
        fim_da_viagem: '2026-12-31T00:00:00.000Z',
      },
    });

    expect(wrapper.text()).toBe('Trip: 12/24/2026 – 12/31/2026');
  });
});
