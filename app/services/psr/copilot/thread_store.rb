class Psr::Copilot::ThreadStore
  KEY_PREFIX = 'PSR_COPILOT_THREADS'.freeze
  TTL_SECONDS = 30.days.to_i
  MAX_THREADS = 10
  MAX_MESSAGES_PER_THREAD = 30
  MAX_TITLE_LENGTH = 80
  LOCK_TTL_SECONDS = 5
  LOCK_MAX_ATTEMPTS = 10
  LOCK_RETRY_DELAY = 0.05

  def initialize(account:, conversation:, user:)
    @account = account
    @conversation = conversation
    @user = user
  end

  def list
    read_threads
  end

  def find(thread_id)
    return if thread_id.blank?

    read_threads.find { |thread| thread['id'] == thread_id.to_s }
  end

  def append_exchange(thread_id:, user_content:, assistant_content:, actions: {}, metadata: {})
    with_lock do
      threads = read_threads
      thread = find_or_build_thread(threads, thread_id, user_content)
      now = Time.current.iso8601
      user_message = build_message(role: 'user', content: user_content, created_at: now)
      assistant_message = build_message(
        role: 'assistant',
        content: assistant_content,
        created_at: now,
        actions: actions,
        metadata: metadata
      )

      updated = update_thread_messages(thread, [user_message, assistant_message], now)
      save_threads(promote_thread(threads, updated))
      { thread: updated, user_message: user_message, assistant_message: assistant_message }
    end
  end

  def delete(thread_id)
    return false if thread_id.blank?

    with_lock do
      threads = read_threads
      remaining = threads.reject { |thread| thread['id'] == thread_id.to_s }
      return false if remaining.size == threads.size

      save_threads(remaining)
      true
    end
  end

  def storage_key
    "#{KEY_PREFIX}:acct:#{@account.id}:conv:#{@conversation.id}:user:#{@user.id}"
  end

  def lock_key
    "#{storage_key}:lock"
  end

  private

  def with_lock
    token = acquire_lock
    yield
  ensure
    release_lock(token) if token
  end

  def acquire_lock
    token = SecureRandom.uuid
    LOCK_MAX_ATTEMPTS.times do |attempt|
      return token if Redis::Alfred.set(lock_key, token, nx: true, ex: LOCK_TTL_SECONDS)

      sleep(LOCK_RETRY_DELAY) if attempt < LOCK_MAX_ATTEMPTS - 1
    end

    Rails.logger.warn("[PSR::Copilot] Could not acquire thread store lock for #{storage_key}")
    nil
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError => e
    Rails.logger.warn("[PSR::Copilot] Failed acquiring thread store lock for #{storage_key}: #{e.class}")
    nil
  end

  def release_lock(token)
    Redis::Alfred.delete_if_equals(lock_key, token)
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError => e
    Rails.logger.warn("[PSR::Copilot] Failed releasing thread store lock for #{storage_key}: #{e.class}")
  end

  def read_threads
    raw = Redis::Alfred.get(storage_key)
    return [] if raw.blank?

    parsed = JSON.parse(raw)
    parsed.is_a?(Array) ? parsed.select { |item| item.is_a?(Hash) && item['id'].present? } : []
  rescue JSON::ParserError, Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError => e
    Rails.logger.warn("[PSR::Copilot] Failed reading thread store for #{storage_key}: #{e.class}")
    []
  end

  def save_threads(threads)
    bounded = threads.first(MAX_THREADS)
    if bounded.empty?
      Redis::Alfred.delete(storage_key)
    else
      Redis::Alfred.set(storage_key, bounded.to_json, ex: TTL_SECONDS)
    end
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError => e
    Rails.logger.warn("[PSR::Copilot] Failed saving thread store for #{storage_key}: #{e.class}")
  end

  def find_or_build_thread(threads, thread_id, fallback_title)
    existing = thread_id.present? ? threads.find { |thread| thread['id'] == thread_id.to_s } : nil
    return existing if existing

    now = Time.current.iso8601
    {
      'id' => SecureRandom.uuid,
      'title' => build_title(fallback_title),
      'created_at' => now,
      'updated_at' => now,
      'messages' => []
    }
  end

  def build_title(text)
    cleaned = text.to_s.squish
    cleaned.presence&.truncate(MAX_TITLE_LENGTH) || 'Nova conversa'
  end

  def build_message(role:, content:, created_at:, actions: {}, metadata: {})
    {
      'id' => SecureRandom.uuid,
      'role' => role,
      'content' => content.to_s,
      'actions' => actions.is_a?(Hash) ? actions.deep_stringify_keys : {},
      'metadata' => metadata.is_a?(Hash) ? metadata.deep_stringify_keys : {},
      'created_at' => created_at
    }
  end

  def update_thread_messages(thread, new_messages, timestamp)
    existing_messages = Array(thread['messages']).select { |msg| msg.is_a?(Hash) }
    trimmed = (existing_messages + new_messages).last(MAX_MESSAGES_PER_THREAD)

    thread.merge(
      'updated_at' => timestamp,
      'messages' => trimmed
    )
  end

  def promote_thread(threads, updated_thread)
    others = threads.reject { |thread| thread['id'] == updated_thread['id'] }
    [updated_thread, *others].first(MAX_THREADS)
  end
end
