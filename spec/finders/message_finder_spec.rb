require 'rails_helper'

describe MessageFinder do
  subject(:message_finder) { described_class.new(conversation, params) }

  let!(:account) { create(:account) }
  let!(:user) { create(:user, account: account) }
  let!(:inbox) { create(:inbox, account: account) }
  let!(:contact) { create(:contact, email: nil) }
  let!(:conversation) do
    create(:conversation, account: account, inbox: inbox, assignee: user, contact: contact)
  end

  before do
    create(:message, account: account, inbox: inbox, conversation: conversation)
    create(:message, message_type: 'activity', account: account, inbox: inbox, conversation: conversation)
    create(:message, message_type: 'activity', account: account, inbox: inbox, conversation: conversation)
    # this outgoing message creates 2 additional messages because of the email hook execution service
    create(:message, message_type: 'outgoing', account: account, inbox: inbox, conversation: conversation)
  end

  describe '#perform' do
    context 'with filter_internal_messages false' do
      let(:params) { { filter_internal_messages: false } }

      it 'filter conversations by status' do
        result = message_finder.perform
        expect(result.count).to be 6
      end
    end

    context 'with filter_internal_messages true' do
      let(:params) { { filter_internal_messages: true } }

      it 'filter conversations by status' do
        result = message_finder.perform
        expect(result.count).to be 4
      end
    end

    context 'with before attribute' do
      let!(:outgoing) { create(:message, message_type: 'outgoing', account: account, inbox: inbox, conversation: conversation) }
      let(:params) { { before: outgoing.id } }

      it 'filter conversations by status' do
        result = message_finder.perform
        expect(result.count).to be 6
      end
    end

    context 'with a before attribute above the message id range' do
      let!(:max_id_message) do
        create(:message, id: described_class::MESSAGE_ID_MAX, account: account, inbox: inbox, conversation: conversation)
      end
      let(:params) { { before: 4_611_686_018_427_387_903 } }

      it 'includes the maximum valid message id without overflowing the database column' do
        expect(message_finder.perform).to include(max_id_message)
      end
    end

    context 'with after attribute' do
      let(:params) { { after: conversation.messages.first.id } }

      it 'filter conversations by status' do
        result = message_finder.perform
        expect(result.count).to be 5
        expect(result.first.id).to be conversation.messages.second.id
        expect(result.last.message_type).to eq 'outgoing'
      end
    end

    context 'with an after attribute above the message id range' do
      let(:params) { { after: 881_965_304_328 } }

      it 'returns no messages without overflowing the database column' do
        expect(message_finder.perform).to be_empty
      end
    end

    context 'with after and before attribute' do
      let(:params) do
        {
          after: conversation.messages.first.id,
          before: conversation.messages.last.id
        }
      end

      it 'filter conversations by status' do
        result = message_finder.perform
        expect(result.count).to be 5
        expect(result.last.id).to be conversation.messages[-2].id
      end
    end

    context 'with a before attribute when an older message has a higher id' do
      let!(:cursor_message) do
        create(:message, account: account, inbox: inbox, conversation: conversation, created_at: 1.day.ago)
      end
      let!(:historical_message) do
        create(:message, account: account, inbox: inbox, conversation: conversation, created_at: 3.days.ago)
      end
      let(:params) { { before: cursor_message.id } }

      it 'returns messages older than the cursor message even if their id is higher' do
        expect(historical_message.id).to be > cursor_message.id
        result = message_finder.perform
        expect(result).to include(historical_message)
        expect(result).not_to include(cursor_message)
      end
    end

    context 'with a before attribute when messages share the exact same created_at' do
      let(:fixed_time) { 2.days.ago.change(usec: 0) }
      let!(:first_same_time) do
        create(:message, account: account, inbox: inbox, conversation: conversation, created_at: fixed_time)
      end
      let!(:second_same_time) do
        create(:message, account: account, inbox: inbox, conversation: conversation, created_at: fixed_time)
      end
      let(:params) { { before: second_same_time.id } }

      it 'breaks ties deterministically using id' do
        result = message_finder.perform
        expect(result).to include(first_same_time)
        expect(result).not_to include(second_same_time)
      end
    end

    context 'with a before attribute that does not exist in conversation messages' do
      let(:params) { { before: 999_999 } }

      it 'falls back to id < before_id query' do
        result = message_finder.perform
        expect(result).not_to be_empty
        expect(result.map(&:id)).to all(be < 999_999)
      end
    end

    context 'with after and before attributes above the message id range' do
      let!(:max_id_message) do
        create(:message, id: described_class::MESSAGE_ID_MAX, account: account, inbox: inbox, conversation: conversation)
      end
      let(:params) do
        {
          after: 881_965_304_328,
          before: 4_611_686_018_427_387_903
        }
      end

      it 'returns no messages' do
        result = message_finder.perform

        expect(result).to be_empty
        expect(result).not_to include(max_id_message)
      end
    end

    context 'with an after attribute when retroactive historical messages have higher ids' do
      let!(:live_first) do
        create(:message, account: account, inbox: inbox, conversation: conversation, created_at: 2.hours.ago.change(usec: 0))
      end
      let!(:live_second) do
        create(:message, account: account, inbox: inbox, conversation: conversation, created_at: 1.hour.ago.change(usec: 0))
      end
      let!(:historical_older) do
        create(
          :message,
          account: account,
          inbox: inbox,
          conversation: conversation,
          created_at: 3.days.ago.change(usec: 0),
          historical_import: true,
          additional_attributes: { 'ryze_historical_sync' => true }
        )
      end

      it 'excludes older historical messages with higher ids and returns only newer messages' do
        expect(historical_older.id).to be > live_second.id

        result = described_class.new(conversation, { after: live_first.id }).perform
        expect(result).to include(live_second)
        expect(result).not_to include(live_first, historical_older)
      end

      it 'returns chronologically newer live messages when cursor is a historical message with a higher id' do
        result = described_class.new(conversation, { after: historical_older.id }).perform
        expect(result).to include(live_first, live_second)
        expect(result).not_to include(historical_older)
        expect(result.index(live_first)).to be < result.index(live_second)
      end

      it 'breaks created_at ties deterministically by id' do
        tie_time = 30.minutes.ago.change(usec: 0)
        first_tie = create(:message, account: account, inbox: inbox, conversation: conversation, created_at: tie_time)
        second_tie = create(:message, account: account, inbox: inbox, conversation: conversation, created_at: tie_time)
        third_tie = create(:message, account: account, inbox: inbox, conversation: conversation, created_at: tie_time)

        result = described_class.new(conversation, { after: first_tie.id }).perform
        expect(result.select { |m| [first_tie.id, second_tie.id, third_tie.id].include?(m.id) }).to eq([second_tie, third_tie])
      end

      it 'falls back to id > after_id when the after cursor does not exist in the conversation' do
        result = described_class.new(conversation, { after: live_second.id + 10_000 }).perform
        expect(result).to be_empty
      end
    end

    context 'with after and before attributes when retroactive historical messages have higher ids' do
      let!(:live_start) do
        create(:message, account: account, inbox: inbox, conversation: conversation, created_at: 3.hours.ago.change(usec: 0))
      end
      let!(:live_middle) do
        create(:message, account: account, inbox: inbox, conversation: conversation, created_at: 2.hours.ago.change(usec: 0))
      end
      let!(:live_end) do
        create(:message, account: account, inbox: inbox, conversation: conversation, created_at: 1.hour.ago.change(usec: 0))
      end
      let!(:historical_before_range) do
        create(
          :message,
          account: account,
          inbox: inbox,
          conversation: conversation,
          created_at: 2.days.ago.change(usec: 0),
          historical_import: true,
          additional_attributes: { 'ryze_historical_sync' => true }
        )
      end
      let!(:historical_inside_range) do
        create(
          :message,
          account: account,
          inbox: inbox,
          conversation: conversation,
          created_at: 2.hours.ago.change(usec: 0) - 10.minutes,
          historical_import: true,
          additional_attributes: { 'ryze_historical_sync' => true }
        )
      end

      it 'filters chronologically instead of by raw id range' do
        expect(historical_before_range.id).to be > live_end.id
        expect(historical_inside_range.id).to be > live_end.id

        result = described_class.new(conversation, { after: live_start.id, before: live_end.id }).perform
        expect(result).to eq([live_start, historical_inside_range, live_middle])
      end

      it 'supports jumping from an imported historical message (higher id) to a newer live message (lower id)' do
        result = described_class.new(conversation, { after: historical_before_range.id, before: live_middle.id }).perform
        expect(result).to eq([historical_before_range, live_start, historical_inside_range])
      end

      it 'breaks created_at ties deterministically at both inclusive after and exclusive before bounds' do
        tie_time = 20.minutes.ago.change(usec: 0)
        tie_one = create(:message, account: account, inbox: inbox, conversation: conversation, created_at: tie_time)
        tie_two = create(:message, account: account, inbox: inbox, conversation: conversation, created_at: tie_time)
        tie_three = create(:message, account: account, inbox: inbox, conversation: conversation, created_at: tie_time)

        result = described_class.new(conversation, { after: tie_one.id, before: tie_three.id }).perform
        expect(result).to eq([tie_one, tie_two])
      end

      it 'applies temporal after filter when before is oversized' do
        result = described_class.new(
          conversation,
          { after: live_middle.id, before: 4_611_686_018_427_387_903 }
        ).perform
        expect(result).to include(live_middle, live_end)
        expect(result).not_to include(live_start, historical_before_range, historical_inside_range)
      end
    end
  end
end
