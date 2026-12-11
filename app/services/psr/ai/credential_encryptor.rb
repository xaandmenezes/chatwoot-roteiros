class Psr::Ai::CredentialEncryptor
  KEY_SALT = 'psr ai provider credentials'.freeze
  CIPHER = 'aes-256-gcm'.freeze

  def initialize(account)
    @account = account
  end

  def encrypt(plain_key, provider_id)
    encryptor.encrypt_and_sign(plain_key, purpose: purpose_for(provider_id))
  end

  def decrypt(encrypted_key, provider_id)
    return '' if encrypted_key.blank?

    encryptor.decrypt_and_verify(encrypted_key, purpose: purpose_for(provider_id))
  end

  private

  def encryptor
    @encryptor ||= begin
      secret = Rails.application.key_generator.generate_key(KEY_SALT, 32)
      ActiveSupport::MessageEncryptor.new(secret, cipher: CIPHER)
    end
  end

  def purpose_for(provider_id)
    "psr-ai-account-#{@account.id}-provider-#{provider_id}"
  end
end
