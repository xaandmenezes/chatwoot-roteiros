require 'rails_helper'

RSpec.describe Conversations::WaitingInitialReply do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:admin_bridge) { create(:user, account: account, role: :administrator) }
  let(:agent_bot) { create(:agent_bot, account: account) }

  describe '.match? and .scope' do
    it 'matches a conversation with incoming message(s) followed by 1 automated admin bridge greeting' do
      conversation = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Oi')
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Quero info')
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :outgoing, sender: admin_bridge, content: 'Olá! Bem-vindo!',
                       additional_attributes: { ryze_native_bridge_mirror: true })

      expect(described_class.match?(conversation)).to be(true)
      expect(described_class.scope(account.conversations).pluck(:id)).to eq([conversation.id])
    end

    it 'matches when the automated greeting comes from an automation rule or agent bot' do
      automation_conv = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: automation_conv, message_type: :incoming, content: 'Oi')
      create(:message, :bot_message, account: account, inbox: inbox, conversation: automation_conv,
                                     content: 'Auto', content_attributes: { automation_rule_id: 12 })

      bot_conv = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: bot_conv, message_type: :incoming, content: 'Oi')
      create(:message, account: account, inbox: inbox, conversation: bot_conv,
                       message_type: :outgoing, sender: agent_bot, content: 'Bot')

      expect(described_class.ids_for([automation_conv, bot_conv])).to eq(Set[automation_conv.id, bot_conv.id])
    end

    it 'stays waiting when activity messages or private notes are added afterwards' do
      conversation = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Oi')
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :outgoing, sender: admin_bridge, content: 'Bem-vindo!')
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :activity, content: 'Atribuído a agente')
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :outgoing, private: true, sender: agent, content: 'Nota interna')

      expect(described_class.match?(conversation)).to be(true)
    end

    it 'does not match after the customer replies to the automated greeting' do
      conversation = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :incoming, content: 'Oi', created_at: 3.minutes.ago)
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :outgoing, sender: admin_bridge, content: 'Bem-vindo!', created_at: 2.minutes.ago)
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :incoming, content: 'Quero ir sábado', created_at: 1.minute.ago)

      expect(described_class.match?(conversation)).to be(false)
    end

    it 'does not match incoming-only, outbound-only, or human-replied conversations' do
      incoming_only = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: incoming_only, message_type: :incoming, content: 'Oi')

      outbound_only = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: outbound_only,
                       message_type: :outgoing, sender: admin_bridge, content: 'Avalie no Google')

      agent_replied = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: agent_replied, message_type: :incoming, content: 'Oi')
      create(:message, account: account, inbox: inbox, conversation: agent_replied,
                       message_type: :outgoing, sender: agent, content: 'Oi, posso ajudar?')

      direct_admin_reply = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: direct_admin_reply, message_type: :incoming, content: 'Oi')
      create(:message, account: account, inbox: inbox, conversation: direct_admin_reply,
                       message_type: :outgoing, sender: admin_bridge, content: 'Resposta manual',
                       additional_attributes: { Ryze::OutboundDelivery::DELIVERY_KEY => { 'state' => 'confirmed' } })

      forwarded_reply = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: forwarded_reply, message_type: :incoming, content: 'Oi')
      create(:message, account: account, inbox: inbox, conversation: forwarded_reply,
                       message_type: :outgoing, sender: admin_bridge, content: 'Encaminhada',
                       content_attributes: { forwarded_message_id: 99 })

      multi_outgoing = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: multi_outgoing, message_type: :incoming, content: 'Oi')
      2.times do
        create(:message, account: account, inbox: inbox, conversation: multi_outgoing,
                         message_type: :outgoing, sender: admin_bridge, content: 'Resp')
      end

      all_non_waiting = [incoming_only, outbound_only, agent_replied, direct_admin_reply, forwarded_reply, multi_outgoing]
      expect(described_class.ids_for(all_non_waiting)).to be_empty
    end

    it 'does not match once an agent follows up after the automated greeting' do
      conversation = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :incoming, content: 'Oi', created_at: 3.minutes.ago)
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :outgoing, sender: admin_bridge, content: 'Bem-vindo!', created_at: 2.minutes.ago)
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :outgoing, sender: agent, content: 'Tudo bem?', created_at: 1.minute.ago)

      expect(described_class.match?(conversation)).to be(false)
    end

    it 'matches multi-message explicit bot or automation sequences before any human reply' do
      conversation = create(:conversation, account: account, inbox: inbox, assignee: agent)
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Oi')
      create(:message, :bot_message, account: account, inbox: inbox, conversation: conversation,
                                     content: 'Olá!', content_attributes: { automation_rule_id: 12 })
      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :outgoing, sender: agent_bot, content: 'Qual passeio você procura?')

      expect(described_class.match?(conversation)).to be(true)
    end

    it 'matches a reopened conversation when the customer returns and only receives an automated greeting' do
      reopened = travel_to(3.days.ago) do
        conv = create(:conversation, account: account, inbox: inbox, assignee: agent)
        create(:message, account: account, inbox: inbox, conversation: conv, message_type: :incoming, content: 'Oi antigo')
        create(:message, account: account, inbox: inbox, conversation: conv, message_type: :outgoing, sender: agent, content: 'Atendido antes')
        conv.resolved!
        conv
      end

      create(:message, account: account, inbox: inbox, conversation: reopened, message_type: :incoming, content: 'Voltei hoje')
      create(:message, account: account, inbox: inbox, conversation: reopened,
                       message_type: :outgoing, sender: admin_bridge, content: 'Olá! Bem-vindo!')

      outbound_reopened = travel_to(3.days.ago) do
        conv = create(:conversation, account: account, inbox: inbox, assignee: agent)
        create(:message, account: account, inbox: inbox, conversation: conv, message_type: :incoming, content: 'Oi antigo')
        create(:message, account: account, inbox: inbox, conversation: conv, message_type: :outgoing, sender: agent, content: 'Atendido antes')
        conv.resolved!
        conv
      end
      outbound_reopened.open!
      create(:message, account: account, inbox: inbox, conversation: outbound_reopened,
                       message_type: :outgoing, sender: admin_bridge, content: 'Avalie no Google')

      expect(described_class.match?(reopened.reload)).to be(true)
      expect(described_class.match?(outbound_reopened.reload)).to be(false)
    end
  end

  describe '.filter_sql_for_user' do
    it 'counts only waiting conversations assigned to the given user' do
      my_waiting = create(:conversation, account: account, inbox: inbox, assignee: agent)
      other_waiting = create(:conversation, account: account, inbox: inbox, assignee: other_agent)
      unassigned_waiting = create(:conversation, account: account, inbox: inbox, assignee: nil)

      [my_waiting, other_waiting, unassigned_waiting].each do |chat|
        create(:message, account: account, inbox: inbox, conversation: chat, message_type: :incoming, content: 'Oi')
        create(:message, account: account, inbox: inbox, conversation: chat,
                         message_type: :outgoing, sender: admin_bridge, content: 'Bem-vindo!')
      end

      count = account.conversations.pick(Arel.sql("COUNT(*) FILTER (WHERE #{described_class.filter_sql_for_user(agent.id)})"))
      expect(count).to eq(1)
    end
  end
end
