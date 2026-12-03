# frozen_string_literal: true

require 'zip'

# SIDECAR FILE INGEST:
# rubocop:disable Metrics/ModuleLength
module SidecarFileIngest
  extend ActiveSupport::Concern

  SIDECAR_FULLTEXT_TYPE = 'fulltext'
  SIDECAR_TEXT_ORIGIN = 'uploaded'

  # Pulls the CSV out of the uploaded zip and saves it on the batch process.
  def read_sidecar_zip(value)
    @sidecar_zip_path = value.path
    Zip::File.open(@sidecar_zip_path) do |zip|
      csv_entry = find_sidecar_csv_entry(zip)
      # get_input_stream.read reads the CSV into a string. Its from the rubyzip gem.
      self[:csv] = csv_entry.get_input_stream.read.force_encoding('UTF-8').delete_prefix("\uFEFF")
    end
  end

  # Builds the S3 path where this batch's zip is temporarily stored.
  def remote_sidecar_zip_path
    "batch/sidecar/#{id}/#{file_name}"
  end

  # Copies the uploaded zip to S3 so the background job can download it later.
  def stage_sidecar_zip
    S3Service.upload_file(remote_sidecar_zip_path, @sidecar_zip_path)
    true
  rescue => e
    batch_processing_event("Unable to stage zip file for processing: #{e.message}", 'failed')
    false
  end

  # Goes through each parent in the CSV and uploads its children's text files, saving the text info on each child.
  # rubocop:disable Metrics/AbcSize
  # rubocop:disable Metrics/MethodLength
  def sidecar_file_ingest
    self.admin_set = ''
    sets = admin_set
    with_sidecar_zip do |zip|
      parsed_csv.each_with_index do |row, index|
        row_number = index + 2
        parent_object = ParentObject.find_by(oid: row['oid'].to_i)
        unless parent_object
          batch_processing_event("Skipping row [#{row_number}] with unknown Parent: #{row['oid']}", 'Skipped Row')
          next
        end

        add_admin_set_to_bp(sets, parent_object)
        save!
        attach_item(parent_object)

        unless row['file_type'].to_s.strip.casecmp?(SIDECAR_FULLTEXT_TYPE)
          batch_processing_event("Skipping row [#{row_number}] for Parent: #{parent_object.oid}, unsupported file_type: #{row['file_type']}", 'Skipped Row')
          next
        end

        parent_object.processing_event("Parent #{parent_object.oid} is being processed", 'processing-queued')
        sidecar_text_entries(zip, parent_object.oid).each do |entry|
          child_object = parent_object.child_objects.find_by(oid: File.basename(entry.name, '.txt').to_i)
          unless child_object
            batch_processing_event("Skipping #{entry.name}, not a child of Parent: #{parent_object.oid}", 'Skipped Row')
            next
          end

          attach_item(child_object)
          next unless user_update_child_permission(child_object, parent_object)
          ingest_sidecar_text(child_object, entry, row['file_notes'])
        end
        parent_object.processing_event("Parent #{parent_object.oid} has been updated", 'update-complete')
      end
    end
  ensure
    remove_staged_sidecar_zip
  end
  # rubocop:enable Metrics/AbcSize
  # rubocop:enable Metrics/MethodLength

  private

  # Finds the CSV file in the zip.
  def find_sidecar_csv_entry(zip)
    zip.entries.find { |entry| entry.name.end_with?('.csv') && !File.basename(entry.name).start_with?('.') }
  end

  # Finds all the .txt files in a parent's folder in the zip.
  def sidecar_text_entries(zip, parent_oid)
    zip.entries.select do |entry|
      folder = File.dirname(entry.name)
      entry.name.end_with?('.txt') &&
        !File.basename(entry.name).start_with?('.') &&
        (folder == parent_oid.to_s || folder.end_with?("/#{parent_oid}"))
    end
  end

  # Uploads one child's text file to the OCR bucket and saves the text origin, note, time, and user on the child.
  def ingest_sidecar_text(child_object, entry, file_note)
    S3Service.upload_full_text(child_object.remote_ocr_path, entry.get_input_stream.read)
    child_object.update!(text_origin: SIDECAR_TEXT_ORIGIN,
                         file_note: file_note,
                         last_text_update: Time.current,
                         fulltext_updated_by: user.uid)
    child_object.processing_event("Full text uploaded for Child #{child_object.oid}", 'update-complete')
  rescue => e
    batch_processing_event("Full text upload failed for Child: #{child_object.oid}: #{e.message}", 'failed')
    child_object.processing_event("Full text upload failed: #{e.message}", 'failed')
  end

  # Downloads the stored zip from S3 to a temp folder and opens it for reading.
  def with_sidecar_zip
    Dir.mktmpdir('sidecar') do |dir|
      local_path = File.join(dir, 'sidecar.zip')
      S3Service.download_to_file(remote_sidecar_zip_path, local_path)
      Zip::File.open(local_path) { |zip| yield zip }
    end
  end

  # Deletes the temporary zip from S3 once the batch is done.
  def remove_staged_sidecar_zip
    S3Service.delete(remote_sidecar_zip_path, ENV['SAMPLE_BUCKET'])
  rescue => e
    Rails.logger.warn("Unable to remove staged sidecar zip #{remote_sidecar_zip_path}: #{e.message}")
  end
end
# rubocop:enable Metrics/ModuleLength
