json.extract! sticker, :id, :title, :category, :pack_name, :pack_publisher,
              :effective_pack_name, :effective_pack_publisher,
              :animated, :width, :height, :archived_at, :created_at, :updated_at
json.archived sticker.archived?
json.file_version sticker.file_version
json.filename sticker.download_filename
json.content_type sticker.file.content_type if sticker.file.attached?
json.file_size sticker.file.byte_size if sticker.file.attached?
json.image_url Rails.application.routes.url_helpers.download_api_v1_account_sticker_path(Current.account.id, sticker.id)
