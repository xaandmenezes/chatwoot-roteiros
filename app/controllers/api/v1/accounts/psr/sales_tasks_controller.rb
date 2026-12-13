class Api::V1::Accounts::Psr::SalesTasksController < Api::V1::Accounts::BaseController
  before_action :ensure_dashboard_user
  before_action :set_sales_task, only: [:update, :destroy, :complete, :reopen]

  def index
    Psr::SalesTaskNotificationDispatcher.dispatch_due_for_user!(account: Current.account, user: Current.user)

    tasks = Psr::SalesTask.visible_to(Current.user, Current.account)
                          .includes(:conversation, user: { avatar_attachment: :blob }, contact: { avatar_attachment: :blob })
                          .ordered_by_due
                          .to_a
    now = Time.current
    counts = build_bucket_counts(tasks, now)
    filtered = filter_tasks(tasks, now)

    response.headers['Cache-Control'] = 'no-store'
    render json: {
      payload: filtered.map { |task| serialize_task(task, now: now) },
      meta: { counts: counts }
    }
  end

  def create
    attrs = create_task_params
    conversation = resolve_conversation(attrs[:conversation_display_id].presence || attrs[:conversation_id].presence)
    contact = resolve_contact(attrs[:contact_id], conversation)
    assignee = resolve_assignee(attrs[:user_id])

    task = Current.account.psr_sales_tasks.create!(
      user: assignee,
      created_by: Current.user,
      conversation: conversation,
      contact: contact,
      title: attrs[:title],
      description: attrs[:description],
      due_at: attrs[:due_at]
    )

    render json: { payload: serialize_task(task) }, status: :created
  end

  def update
    attrs = update_task_params
    updates = attrs.slice(:title, :description, :due_at, :status).to_h
    return render_could_not_create_error('Invalid status') if invalid_status?(updates)

    assign_admin_user_update(updates, attrs)
    @sales_task.update!(updates)
    render json: { payload: serialize_task(@sales_task) }
  end

  def destroy
    @sales_task.destroy!
    head :no_content
  end

  def complete
    @sales_task.update!(status: :completed)
    render json: { payload: serialize_task(@sales_task) }
  end

  def reopen
    @sales_task.update!(status: :pending)
    render json: { payload: serialize_task(@sales_task) }
  end

  private

  def ensure_dashboard_user
    return if Current.user.is_a?(User) && Current.account_user.present?

    head :forbidden
  end

  def set_sales_task
    @sales_task = Current.account.psr_sales_tasks.find(params[:id])
    raise Pundit::NotAuthorizedError unless @sales_task.user_id == Current.user.id || Current.account_user.administrator?

    authorize @sales_task.conversation, :show? if @sales_task.conversation.present?
  end

  def task_payload_params
    params[:sales_task].present? ? params.require(:sales_task) : params
  end

  def create_task_params
    task_payload_params.permit(:title, :description, :due_at, :contact_id, :conversation_id, :conversation_display_id, :user_id)
  end

  def update_task_params
    task_payload_params.permit(:title, :description, :due_at, :status, :user_id)
  end

  def resolve_conversation(display_id)
    return nil if display_id.blank?

    conversation = Current.account.conversations.find_by!(display_id: display_id)
    authorize conversation, :show?
    conversation
  end

  def resolve_contact(contact_id, conversation)
    return Current.account.contacts.find(contact_id) if contact_id.present?

    conversation&.contact
  end

  def resolve_assignee(requested_user_id)
    return Current.user unless Current.account_user.administrator? && requested_user_id.present?

    Current.account.users.find(requested_user_id)
  end

  def filter_tasks(tasks, now)
    result = tasks
    if params[:status].present? && Psr::SalesTask.statuses.key?(params[:status].to_s)
      result = result.select { |task| task.status == params[:status].to_s }
    end
    result = result.select { |task| task.bucket(now: now) == params[:bucket].to_s } if params[:bucket].present?
    result
  end

  def build_bucket_counts(tasks, now)
    counts = { overdue: 0, today: 0, upcoming: 0, completed: 0 }
    tasks.each do |task|
      bucket_name = task.bucket(now: now).to_sym
      counts[bucket_name] += 1 if counts.key?(bucket_name)
    end
    counts
  end

  def invalid_status?(updates)
    updates.key?('status') && !Psr::SalesTask.statuses.key?(updates['status'].to_s)
  end

  def assign_admin_user_update(updates, attrs)
    return unless Current.account_user.administrator? && attrs[:user_id].present?

    updates[:user_id] = Current.account.users.find(attrs[:user_id]).id
  end

  def serialize_task(task, now: Time.current)
    {
      id: task.id, account_id: task.account_id, user_id: task.user_id, created_by_id: task.created_by_id,
      conversation_id: task.conversation_id, conversation_display_id: task.conversation&.display_id,
      contact_id: task.contact_id, contact: serialize_contact(task.contact),
      assignee: serialize_assignee(task.user), title: task.title, description: task.description,
      status: task.status, bucket: task.bucket(now: now), is_overdue: task.overdue?(now)
    }.merge(serialize_task_timestamps(task))
  end

  def serialize_task_timestamps(task)
    {
      due_at: task.due_at&.iso8601,
      completed_at: task.completed_at&.iso8601,
      notified_at: task.notified_at&.iso8601,
      created_at: task.created_at&.iso8601,
      updated_at: task.updated_at&.iso8601
    }
  end

  def serialize_contact(contact)
    return nil if contact.blank?

    can_view = Contacts::PiiVisibility.current_user_can_view_phone?
    {
      id: contact.id,
      name: can_view ? contact.name : Contacts::PiiRedactor.safe_name(contact.name, contact_id: contact.id, phone_number: contact.phone_number),
      phone_number: can_view ? contact.phone_number : nil,
      phone_hidden: !can_view && contact.phone_number.present?,
      thumbnail: contact.avatar_url
    }
  end

  def serialize_assignee(user)
    return nil if user.blank?

    {
      id: user.id,
      name: user.name,
      thumbnail: user.avatar_url
    }
  end
end
