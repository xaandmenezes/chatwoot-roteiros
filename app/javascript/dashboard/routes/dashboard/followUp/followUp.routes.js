import { frontendURL } from '../../../helper/URLHelper';

const FollowUpFunnel = () => import('./FollowUpFunnel.vue');

export default {
  routes: [
    {
      path: frontendURL('accounts/:accountId/follow-up'),
      name: 'viari_follow_up_index',
      meta: {
        permissions: ['administrator', 'agent', 'custom_role'],
      },
      component: FollowUpFunnel,
    },
  ],
};
