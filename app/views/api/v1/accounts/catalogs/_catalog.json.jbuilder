json.extract! catalog, :id, :title, :category, :validity_description, :archived_at, :created_at, :updated_at
json.archived catalog.archived?
json.file_version catalog.file_version
json.filename catalog.pdf_filename
json.file_size catalog.file.byte_size if catalog.file.attached?
json.download_url Rails.application.routes.url_helpers.download_api_v1_account_catalog_path(Current.account.id, catalog.id)
