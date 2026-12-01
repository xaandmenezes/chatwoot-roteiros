import { frontendURL } from '../../../../helper/URLHelper';
import SettingsWrapper from '../SettingsWrapper.vue';
import StickersHome from './Index.vue';

export default {
  routes: [
    {
      path: frontendURL('accounts/:accountId/settings/stickers'),
      component: SettingsWrapper,
      children: [
        {
          path: '',
          name: 'stickers_list',
          meta: {
            permissions: ['administrator'],
          },
          component: StickersHome,
        },
      ],
    },
  ],
};
