class AddPdfDeduplicationIndexToActiveStorageBlobs < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :active_storage_blobs,
              [:checksum, :byte_size, :service_name],
              where: "content_type = 'application/pdf' AND checksum IS NOT NULL",
              name: 'index_active_storage_blobs_on_pdf_dedup',
              algorithm: :concurrently,
              if_not_exists: true
  end
end
