import { frontendURL } from '../../../../helper/URLHelper';
import SettingsWrapper from '../SettingsWrapper.vue';
import CatalogsHome from './Index.vue';

export default {
  routes: [
    {
      path: frontendURL('accounts/:accountId/settings/catalogs'),
      component: SettingsWrapper,
      children: [
        {
          path: '',
          name: 'catalogs_list',
          meta: {
            permissions: ['administrator'],
          },
          component: CatalogsHome,
        },
      ],
    },
  ],
};
