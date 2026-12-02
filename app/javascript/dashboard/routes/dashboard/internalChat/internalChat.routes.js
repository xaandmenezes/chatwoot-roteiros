import { frontendURL } from 'dashboard/helper/URLHelper';
import {
  ROLES,
  CONVERSATION_PERMISSIONS,
} from 'dashboard/constants/permissions.js';
import InternalChatLayout from './InternalChatLayout.vue';

const PERMISSIONS = [...ROLES, ...CONVERSATION_PERMISSIONS];

export const routes = [
  {
    path: frontendURL('accounts/:accountId/internal-chat'),
    name: 'internal_chat_index',
    component: InternalChatLayout,
    meta: {
      permissions: PERMISSIONS,
    },
  },
  {
    path: frontendURL('accounts/:accountId/internal-chat/channels/:channelId'),
    name: 'internal_chat_channel',
    component: InternalChatLayout,
    meta: {
      permissions: PERMISSIONS,
    },
  },
];

export default routes;
