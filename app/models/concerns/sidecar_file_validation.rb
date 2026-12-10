# frozen_string_literal: true

# SIDECAR FILE VALIDATION: checks a sidecar zip before any text is ingested.
module SidecarFileValidation
  extend ActiveSupport::Concern

  SIDECAR_FILE_TYPES = [SidecarFileIngest::SIDECAR_FULLTEXT_TYPE].freeze
  SIDECAR_ERRORS = {
    oid: 'Empty or invalid parent oid. Please ensure oid column contains valid parent OIDs for each parent object.',
    file_type: 'Empty or invalid file_type value. Please use controlled vocabulary term (ex. fulltext).',
    note: 'Empty file_notes value. This field is required. Please add information about the uploaded text.',
    folders: 'Subfolders named with invalid parent oid. Please ensure all subfolders in uploaded directory are named with a valid parent oid.',
    txt: 'Please ensure subdirectories contain .txt files.',
    child_oids: 'Text files named with invalid child oids. Please ensure all text files in uploaded directories are named with valid child oids.'
  }.freeze

  # Logs a failed batch event for every error in the zip and returns true if there were any, so the ingest can stop.
  def sidecar_zip_failed?
    errors = sidecar_zip_errors
    errors.each { |error| batch_processing_event(error, 'failed') }
    errors.any?
  end

  # Returns a message for every error in the zip's spreadsheet and folders, naming the row, folder, or file.
  def sidecar_zip_errors
    folders = nil
    with_sidecar_zip { |zip| folders = sidecar_folders(zip) }
    parents = sidecar_parents
    errors = sidecar_rows.each_with_index.flat_map { |row, index| sidecar_row_errors(row, index + 2, parents, folders) }
    errors + (folders.keys - parents.keys).map { |folder| "Folder #{folder}: #{SIDECAR_ERRORS[:folders]}" }
  end

  private

  # Returns the spreadsheet's rows, or none if the zip had no spreadsheet.
  def sidecar_rows
    parsed_csv || []
  end

  # Looks up the parents named in the spreadsheet, keyed by oid string; blank or non-numeric oids are left out.
  def sidecar_parents
    oids = sidecar_rows.map { |row| row['oid'].to_s.strip }.grep(/\A\d+\z/)
    ParentObject.where(oid: oids).index_by { |parent| parent.oid.to_s }
  end

  # Returns the errors with one spreadsheet row and its parent's subfolder.
  def sidecar_row_errors(row, row_number, parents, folders)
    parent = parents[row['oid'].to_s.strip]
    return [sidecar_row_error(row_number, :oid)] unless parent
    return [sidecar_row_error(row_number, :file_type)] unless SIDECAR_FILE_TYPES.include?(row['file_type'].to_s.strip.downcase)
    errors = row['file_notes'].blank? ? [sidecar_row_error(row_number, :note)] : []
    errors + sidecar_folder_errors(row_number, parent, folders[parent.oid.to_s])
  end

  # Returns the errors with a parent's subfolder: missing, no .txt files, or one message per .txt file that isn't its child.
  def sidecar_folder_errors(row_number, parent, entries)
    return [sidecar_row_error(row_number, :folders)] if entries.nil?
    return [sidecar_row_error(row_number, :txt)] if entries.empty?
    names = entries.map { |entry| File.basename(entry.name, '.txt') }
    child_oids = parent.child_objects.where(oid: names.grep(/\A\d+\z/)).pluck(:oid).map(&:to_s)
    (names - child_oids).map { |name| "File #{parent.oid}/#{name}.txt: #{SIDECAR_ERRORS[:child_oids]}" }
  end

  # Formats an error for a spreadsheet row, matching the "Skipping row [n]" style of other batch events.
  def sidecar_row_error(row_number, kind)
    "Row [#{row_number}]: #{SIDECAR_ERRORS[kind]}"
  end
end
