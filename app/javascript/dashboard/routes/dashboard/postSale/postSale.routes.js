import { frontendURL } from '../../../helper/URLHelper';

const PostSaleFunnel = () => import('./PostSaleFunnel.vue');

export default {
  routes: [
    {
      path: frontendURL('accounts/:accountId/post-sale'),
      name: 'viari_post_sale_index',
      meta: {
        permissions: ['administrator', 'agent', 'custom_role'],
      },
      component: PostSaleFunnel,
    },
  ],
};
