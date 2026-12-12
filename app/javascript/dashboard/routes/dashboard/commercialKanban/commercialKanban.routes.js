import { frontendURL } from 'dashboard/helper/URLHelper';
import {
  ROLES,
  CONVERSATION_PERMISSIONS,
} from 'dashboard/constants/permissions';

const CommercialKanbanBoard = () => import('./CommercialKanbanBoard.vue');

export default {
  routes: [
    {
      path: frontendURL('accounts/:accountId/commercial-kanban'),
      name: 'commercial_kanban_index',
      meta: {
        permissions: [...ROLES, ...CONVERSATION_PERMISSIONS],
      },
      component: CommercialKanbanBoard,
    },
  ],
};
