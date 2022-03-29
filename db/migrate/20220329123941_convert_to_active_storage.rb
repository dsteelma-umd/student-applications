class ConvertToActiveStorage < ActiveRecord::Migration[5.2]
  require 'open-uri'

  def up
    use_sqlite = Rails.env == 'development' || Rails.env == 'tests'

    if use_sqlite
      get_blob_id = 'LAST_INSERT_ROWID()'
    else
      # Postgres
      get_blob_id = 'LASTVAL()'
    end

    if use_sqlite
      active_storage_blob_statement = ActiveRecord::Base.connection.raw_connection.prepare(<<-SQL)
        INSERT INTO active_storage_blobs (
          `key`, filename, content_type, metadata, byte_size, checksum, created_at
        ) VALUES (?, ?, ?, '{}', ?, ?, ?)
      SQL

      active_storage_attachment_statement = ActiveRecord::Base.connection.raw_connection.prepare(<<-SQL)
        INSERT INTO active_storage_attachments (
          name, record_type, record_id, blob_id, created_at
        ) VALUES (?, ?, ?, #{get_blob_id}, ?)
      SQL
    else
      active_storage_blob_statement = ActiveRecord::Base.connection.raw_connection.prepare('active_storage_blob_statement', <<-SQL)
        INSERT INTO active_storage_blobs (
          `key`, filename, content_type, metadata, byte_size, checksum, created_at
        ) VALUES ($1, $2, $3, '{}', $4, $5, $6)
      SQL

      active_storage_attachment_statement = ActiveRecord::Base.connection.raw_connection.prepare('active_storage_attachment_statement', <<-SQL)
        INSERT INTO active_storage_attachments (
          name, record_type, record_id, blob_id, created_at
        ) VALUES ($1, $2, $3, #{get_blob_id}, $4)
      SQL
    end

    Rails.application.eager_load!
    models = ActiveRecord::Base.descendants.reject(&:abstract_class?)

    transaction do
      models.each do |model|
        attachments = model.column_names.map do |c|
          if c =~ /(.+)_file_name$/
            $1
          end
        end.compact

        if attachments.blank?
          next
        end

        model.find_each.each do |instance|
          attachments.each do |attachment|
            if instance.send(attachment).path.blank?
              next
            end

            if use_sqlite
              active_storage_blob_statement.execute(
                  key(instance, attachment),
                  instance.send("#{attachment}_file_name"),
                  instance.send("#{attachment}_content_type"),
                  instance.send("#{attachment}_file_size"),
                  checksum(instance.send(attachment)),
                  instance.send("file_updated_at").iso8601
                )

                active_storage_attachment_statement.execute(
                  attachment,
                  model.name,
                  instance.id,
                  instance.send("file_updated_at").iso8601,
                )
            else
              ActiveRecord::Base.connection.execute_prepared(
                'active_storage_blob_statement', [
                  key(instance, attachment),
                  instance.send("#{attachment}_file_name"),
                  instance.send("#{attachment}_content_type"),
                  instance.send("#{attachment}_file_size"),
                  checksum(instance.send(attachment)),
                  instance.send("file_updated_at").iso8601
                ])

              ActiveRecord::Base.connection.execute_prepared(
                'active_storage_attachment_statement', [
                  attachment,
                  model.name,
                  instance.id,
                  instance.send("file_updated_at").iso8601,
                ])
            end
          end
        end
      end
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end

  private

  def key(instance, attachment)
    SecureRandom.uuid
    # Alternatively:
    # instance.send("#{attachment}_file_name")
  end

  def checksum(attachment)
    # local files stored on disk:
    url = attachment.path
    Digest::MD5.base64digest(File.read(url))

    # remote files stored on another person's computer:
    # url = attachment.url
    # Digest::MD5.base64digest(Net::HTTP.get(URI(url)))
  end
end
