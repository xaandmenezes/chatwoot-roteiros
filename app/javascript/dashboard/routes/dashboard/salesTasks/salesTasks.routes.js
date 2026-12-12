import { frontendURL } from 'dashboard/helper/URLHelper';
import {
  ROLES,
  CONVERSATION_PERMISSIONS,
} from 'dashboard/constants/permissions';

const SalesTasksIndex = () => import('./SalesTasksIndex.vue');

export default {
  routes: [
    {
      path: frontendURL('accounts/:accountId/tasks'),
      name: 'sales_tasks_index',
      meta: {
        permissions: [...ROLES, ...CONVERSATION_PERMISSIONS],
      },
      component: SalesTasksIndex,
    },
  ],
};
