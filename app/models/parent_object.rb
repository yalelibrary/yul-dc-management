# frozen_string_literal: true
# A parent object is the unit of discovery (what is represented as a single record in Blacklight).
# It is synonymous with a parent oid in Ladybird.
require 'fileutils'

class ParentObject < ApplicationRecord # rubocop:disable Metrics/ClassLength
  FIVE_HUNDRED_MB = 524_288_000
  has_paper_trail
  include JsonFile
  include SolrIndexable
  include Statable
  include PdfRepresentable
  include Delayable
  include DigitalObjectManagement
  include DcsActivityStreamManagement
  has_many :dependent_objects, dependent: :destroy
  has_many :child_objects, -> { order('"order" ASC, oid ASC') }, primary_key: 'oid', foreign_key: 'parent_object_oid', dependent: :destroy
  has_many :batch_connections, as: :connectable
  has_many :batch_processes, through: :batch_connections
  has_many :permission_requests, class_name: "OpenWithPermission::PermissionRequest"
  belongs_to :authoritative_metadata_source, class_name: "MetadataSource"
  belongs_to :admin_set
  belongs_to :permission_set, class_name: "OpenWithPermission::PermissionSet", optional: true
  has_one :digital_object_json
  attr_accessor :metadata_update
  attr_accessor :current_batch_process
  attr_accessor :current_batch_connection
  attr_accessor :preservica_folder_architecture
  self.primary_key = 'oid'
  after_save :setup_metadata_job
  # after_update :solr_index_job # we index from the fetch job on create
  after_destroy :solr_delete
  after_destroy :note_deletion
  after_destroy :delayed_jobs_deletion
  after_destroy :pdf_deletion
  after_destroy :digital_object_delete
  after_destroy :mc_activity_stream_delete
  paginates_per 50
  validates :digitization_funding_source, length: { maximum: 255 }
  # rubocop:disable Layout/LineLength
  validates :redirect_to, format: { with: /\A((http|https):\/\/)?(collections-test.|collections-uat.|collections.)?library.yale.edu\/catalog\//, message: " in incorrect format. Please enter DCS url https://collections.library.yale.edu/catalog/123", presence: true, if: proc { visibility == "Redirect" } }
  validates :preservica_uri, presence: true, format: { with: %r{\A/}, message: " in incorrect format. URI must start with a /" }, if: proc { digital_object_source == "Preservica" || digital_object_source == "preservica" }
  validates :preservica_representation_type, format: { with: /\A(Preservation|preservation|Access)/, message: "can't be None when Digital Object Source is Preservica" }, if: proc { digital_object_source == "Preservica" || digital_object_source == "preservica" }
  # rubocop:enable Layout/LineLength
  validate :validate_visibility
  validate :validate_sensitive_materials
  before_save :check_for_redirect
  before_save :check_permission_set

  def check_for_redirect
    if visibility != "Redirect" && will_save_change_to_visibility? && !will_save_change_to_redirect_to?
      self.redirect_to = nil
    elsif redirect_to.present?
      minify
    end
  end

  def minify
    minimal_attr = ['oid', 'use_ladybird', 'generate_manifest', 'from_mets', 'admin_set_id', 'authoritative_metadata_source_id', 'created_at', 'updated_at']

    attributes.keys.each do |key|
      if key == 'visibility'
        self[key.to_sym] = "Redirect"
      elsif key == 'redirect_to'
        self[key.to_sym] = redirect_to
      else
        self[key.to_sym] = nil unless minimal_attr.include? key
      end
    end

    # clear dependent objects
    DependentObject.delete(dependent_objects)
  end

  def self.visibilities
    ['Open with Permission', 'Private', 'Public', 'Redirect', 'Yale Community Only']
  end

  # Options from iiif presentation api 2.1 - see https://iiif.io/api/presentation/2.1/#viewingdirection
  def self.viewing_directions
    [nil, "left-to-right", "right-to-left", "top-to-bottom", "bottom-to-top"]
  end

  # Options from iiif presentation api 2.1 - see https://iiif.io/api/presentation/2.1/#viewinghint
  def self.viewing_hints
    [nil, "individuals", "paged", "continuous"]
  end

  def self.extent_of_digitizations
    [nil, "Completely digitized", "Partially digitized"]
  end

  def validate_visibility
    if visibility == "Open with Permission" && permission_set_id.nil?
      errors.add(:open_with_permisson, "objects must have a Permission Set")
      throw :abort
    elsif ParentObject.visibilities.include?(visibility)
      return true
    end
    self.visibility = 'Private'
  end

  def check_permission_set
    self.permission_set = nil if visibility != "Open with Permission"
  end

  def initialize(attributes = nil)
    super
    self.use_ladybird = true
  end

  def from_upstream_for_the_first_time?
    from_ladybird_for_the_first_time? || from_mets_for_the_first_time? || (from_preservica_for_the_first_time? && (digital_object_source == "Preservica" || digital_object_source == "preservica"))
  end

  def self.cannot_reindex
    return true unless Delayable.active_solr_reindex_jobs.empty?
  end

  # Returns true if last_ladybird_update has changed from nil to some value, indicating initial ladybird fetch
  def from_ladybird_for_the_first_time?
    return true if changes["last_ladybird_update"] &&
                   !changes["last_ladybird_update"][0] &&
                   changes["last_ladybird_update"][1]
    false
  end

  # Returns true if last_mets_update has changed from nil to some value,
  # indicating assigning values from the mets document
  def from_mets_for_the_first_time?
    return true if last_mets_update_before_last_save.nil? && !last_mets_update.nil?
    false
  end

  # Returns true if last_preservica_update has changed from nil to some value,
  # indicating assigning values from the last preservica api call
  def from_preservica_for_the_first_time?
    last_preservica_update.nil?
  end

  def start_states
    ['processing-queued']
  end

  def finished_states
    ['solr-indexed', 'pdf-generated', 'ptiffs-recreated', 'update-complete', 'deleted', 'review-complete']
  end

  # Note - the upsert_all method skips ActiveRecord callbacks, and is entirely
  # database driven. This also makes object creation much faster.
  # rubocop:disable Metrics/PerceivedComplexity
  # rubocop:disable Metrics/MethodLength
  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/AbcSize
  def create_child_records
    if from_mets
      upsert_child_objects(array_of_child_hashes_from_mets)
      upsert_preservica_ingest_child_objects(array_preservica_hashes_from_mets) unless array_preservica_hashes_from_mets.nil?
    elsif digital_object_source == "Preservica" || digital_object_source == "preservica"
      child_hashes = array_of_child_hashes_from_preservica # only call array_of_child_hashes_from_preservica once since it causes all images to be downloaded
      if child_hashes.present?
        unique_child_hashes = child_hashes.uniq { |h| h[:preservica_content_object_uri] }
        valid_child_hashes = validate_child_hashes(unique_child_hashes)
        invalid_child_hashes = unique_child_hashes - valid_child_hashes
        cleanup_child_artifacts(invalid_child_hashes)
        upsert_child_objects(valid_child_hashes) unless valid_child_hashes.empty?
        preservica_rebuild_structure
        self.last_preservica_update = Time.current
      end
    else
      return unless ladybird_json
      return self.child_object_count = 0 if ladybird_json["children"].empty? && parent_model != 'simple'
      upsert_child_objects(array_of_child_hashes)
    end
    self.child_object_count = ChildObject.where(parent_object_oid: oid).count
  end
  # rubocop:enable Metrics/PerceivedComplexity
  # rubocop:enable Metrics/MethodLength
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/AbcSize

  # rubocop:disable Layout/LineLength
  def validate_child_hashes(child_hashes)
    check_for_sha512_checksum
    child_hashes.reject do |h|
      co = ChildObject.find_by(parent_object_oid: oid, sha512_checksum: h[:sha512_checksum])
      co.present? && h[:preservica_content_object_uri] == co.preservica_content_object_uri && h[:preservica_generation_uri] == co.preservica_generation_uri && h[:preservica_bitstream_uri] == co.preservica_bitstream_uri && h[:sha512_checksum] == co.sha512_checksum
    end
  end
  # rubocop:enable Layout/LineLength

  def cleanup_child_artifacts(invalid_child_hashes)
    invalid_child_hashes.each do |child_hash|
      pairtree_path = Partridge::Pairtree.oid_to_pairtree(child_hash[:oid])
      image_mount = ENV['ACCESS_PRIMARY_MOUNT'] || "data"
      directory = format("%02d", pairtree_path.first)
      FileUtils.mkdir_p(File.join(image_mount, directory, pairtree_path))
      access_primary_path = File.join(image_mount, directory, pairtree_path, "#{child_hash[:oid]}.tif")
      File.delete(access_primary_path)
    end
  end

  # rubocop:disable Rails/SkipsModelValidations
  def upsert_child_objects(child_objects_hash)
    raise "One or more of the child objects exists, Unable to create children" if ChildObject.where(oid: child_objects_hash.map { |co| co[:oid] }).exists?
    ChildObject.insert_all(child_objects_hash) unless child_objects_hash.empty?
  end
  # rubocop:enable Rails/SkipsModelValidations

  # rubocop:disable Metrics/AbcSize
  # rubocop:disable Metrics/MethodLength
  def array_of_child_hashes_from_preservica
    check_for_sha512_checksum
    service = PreservicaImageService.new(preservica_uri, admin_set.key)
    images = service.image_list(preservica_representation_type)
    self.preservica_folder_architecture = service.folder_architecture?
    images.map.with_index(1) do |child_hash, index|
      co_oid = ChildObject.find_by(parent_object_oid: oid, sha512_checksum: child_hash[:checksum])&.oid.presence || OidMinterService.generate_oids(1)[0]
      preservica_copy_to_access(child_hash, co_oid)
      child_hash.delete(:bitstream)
      child_hash[:oid] = co_oid
      child_hash[:parent_object_oid] = oid
      child_hash[:order] = index
      child_hash[:last_preservica_update] = Time.current
      child_hash
    end
  end
  # rubocop:enable Metrics/AbcSize
  # rubocop:enable Metrics/MethodLength

  # rubocop:disable Metrics/AbcSize
  # rubocop:disable Metrics/MethodLength
  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity
  def preservica_copy_to_access(child_hash, co_oid)
    pairtree_path = Partridge::Pairtree.oid_to_pairtree(co_oid)
    image_mount = ENV['ACCESS_PRIMARY_MOUNT'] || "data"
    directory = format("%02d", pairtree_path.first)
    FileUtils.mkdir_p(File.join(image_mount, directory, pairtree_path))
    access_primary_path = File.join(image_mount, directory, pairtree_path, "#{co_oid}.tif")
    begin
      child_hash[:bitstream].download_to_file(access_primary_path)
    rescue StandardError => e
      processing_event(e.to_s, "failed")
      raise e.to_s
    end
  end
  # rubocop:enable Metrics/AbcSize
  # rubocop:enable Metrics/MethodLength
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  # rubocop:disable Metrics/MethodLength
  def preservica_copy_canvases_to_range(child_hashes)
    child_hashes.each do |child_hash|
      range = StructureRange.preservica_built.find_or_create_by!(
        resource_id: child_hash[:preservica_information_object_id],
        parent_object_oid: oid
      )
      range.update!(
        label: child_hash[:preservica_folder_label],
        position: child_hash[:preservica_folder_index]
      )
      canvas = StructureCanvas.preservica_built.find_or_create_by!(
        resource_id: IiifRangeBuilder.child_id_to_uri(child_hash[:oid], oid),
        parent_object_oid: oid,
        child_object_oid: child_hash[:oid]
      )
      canvas.update!(
        label: child_hash[:caption],
        position: child_hash[:preservica_content_object_index],
        structure_id: range.id
      )
      range.structures << canvas
      range.save!
    end
  end
  # rubocop:enable Metrics/MethodLength

  def preservica_add_structure_to_manifest(child_hashes)
    ranges = child_hashes.filter_map do |child_hash|
      StructureRange.preservica_built.find_by(
        resource_id: child_hash[:preservica_information_object_id],
        parent_object_oid: oid
      )
    end.uniq

    ranges.each { |range| range.update!(top_level: range.structure_id.nil?) }
  end

  # rubocop:disable Rails/SkipsModelValidations
  def upsert_preservica_ingest_child_objects(preservica_ingest_hash)
    PreservicaIngest.insert_all(preservica_ingest_hash)
  end
  # rubocop:enable Rails/SkipsModelValidations

  # TODO: remove rubocop disable once need for preservica logging is no more
  # rubocop:disable Lint/UnderscorePrefixedVariableName
  # rubocop:disable Layout/LineLength
  def sync_from_preservica(_local_children_hash, preservica_children_hash)
    check_for_sha512_checksum
    Rails.logger.info "************ parent_object.rb # sync_from_preservica +++ hits method with local and preservica children - (local_children_hash keys count): #{_local_children_hash.keys.count} && (preservica_children_hash key count): #{preservica_children_hash.keys.count} *************"
    # iterate through local hashes and remove any children no longer found on preservica
    child_objects.each do |co|
      co.destroy! unless found_in_preservica(co.sha512_checksum, preservica_children_hash)
    end
    child_objects.reset
    # iterate through preservica and update when local version found, collect unmatched as new
    new_children_data = sync_from_preservica_update_existing_children(preservica_children_hash)
    create_new_preservica_children(new_children_data) if new_children_data.present?
    self.last_preservica_update = Time.current
    preservica_rebuild_structure
    self.generate_manifest = true
    sync_from_preservica_update_all_ptiffs
  end
  # rubocop:enable Lint/UnderscorePrefixedVariableName
  # rubocop:enable Layout/LineLength

  # Rebuilds the IIIF structure from the persisted child objects, for both ingest and resync.
  # Building from the children rather than from a hash of just-changed ones keeps the structure
  # complete when only a subset of children is new.
  def preservica_rebuild_structure
    placements = preservica_range_placements
    # Only ever clear rows this flow owns; structures built in the editor are left alone. Wiping
    # first still lets a change from a folder to a flat object drop the Preservica ranges.
    IiifRangeBuilder.new.destroy_existing_structure_by_parent_oid(oid, source: Structure::PRESERVICA)
    return unless preservica_folder_architecture

    child_objects.reset
    child_hashes = child_objects.order(:order).filter_map do |co|
      next if co.preservica_information_object_id.blank?

      { oid: co.oid,
        caption: co.caption,
        preservica_information_object_id: co.preservica_information_object_id,
        preservica_folder_label: co.preservica_folder_label,
        preservica_folder_index: co.preservica_folder_index,
        preservica_content_object_index: co.preservica_content_object_index }
    end
    return if child_hashes.empty?

    preservica_copy_canvases_to_range(child_hashes)
    preservica_restore_range_placements(placements)
    preservica_add_structure_to_manifest(child_hashes)
  end

  # Where the editor put each Preservica range, so a rebuild regenerates the range's label and
  # canvases without yanking it back out of the hand-built range it was filed under.
  def preservica_range_placements
    StructureRange.preservica_built.where(parent_object_oid: oid).where.not(structure_id: nil)
                  .pluck(:resource_id, :structure_id, :position)
                  .to_h { |resource_id, structure_id, position| [resource_id, [structure_id, position]] }
  end

  def preservica_restore_range_placements(placements)
    placements.each do |resource_id, (structure_id, position)|
      next unless Structure.exists?(id: structure_id)

      range = StructureRange.preservica_built.find_by(parent_object_oid: oid, resource_id: resource_id)
      range&.update!(structure_id: structure_id, position: position)
    end
  end

  # rubocop:disable Metrics/AbcSize
  # rubocop:disable Metrics/MethodLength
  def sync_from_preservica_update_existing_children(preservica_children_hash)
    new_children = []
    preservica_children_hash.each_value do |value|
      co = ChildObject.where(parent_object_oid: oid).where("LOWER(sha512_checksum) = ?", value[:checksum]&.downcase).first
      if co.nil?
        new_children << value
        next
      end
      co.pyramidal_tiff.force_update = true
      co.order = value[:order]
      co.preservica_content_object_uri = value[:content_uri]
      co.preservica_generation_uri = value[:generation_uri]
      co.preservica_bitstream_uri = value[:bitstream_uri]
      co.sha512_checksum = value[:checksum]&.downcase
      co.preservica_information_object_id = value[:preservica_information_object_id]
      co.preservica_folder_label = value[:preservica_folder_label]
      co.preservica_folder_index = value[:preservica_folder_index]
      co.preservica_content_object_index = value[:preservica_content_object_index]
      co.last_preservica_update = Time.current
      preservica_copy_to_access(value, co.oid)
      co.save!
    end
    new_children
  end
  # rubocop:enable Metrics/AbcSize
  # rubocop:enable Metrics/MethodLength

  # rubocop:disable Rails/SkipsModelValidations
  # rubocop:disable Metrics/MethodLength
  def create_new_preservica_children(new_children_data)
    new_children_data = new_children_data.uniq { |h| h[:content_uri] }
    child_hashes = new_children_data.map do |child_data|
      co_oid = OidMinterService.generate_oids(1)[0]
      preservica_copy_to_access(child_data, co_oid)
      {
        oid: co_oid,
        parent_object_oid: oid,
        order: child_data[:order],
        preservica_content_object_uri: child_data[:content_uri],
        preservica_generation_uri: child_data[:generation_uri],
        preservica_bitstream_uri: child_data[:bitstream_uri],
        sha512_checksum: child_data[:checksum]&.downcase,
        caption: child_data[:bitstream]&.filename,
        preservica_information_object_id: child_data[:preservica_information_object_id],
        preservica_folder_label: child_data[:preservica_folder_label],
        preservica_folder_index: child_data[:preservica_folder_index],
        preservica_content_object_index: child_data[:preservica_content_object_index],
        last_preservica_update: Time.current
      }
    end
    ChildObject.insert_all(child_hashes) unless child_hashes.empty?
    self.child_object_count = ChildObject.where(parent_object_oid: oid).count
  end
  # rubocop:enable Rails/SkipsModelValidations
  # rubocop:enable Metrics/MethodLength

  def sync_from_preservica_update_all_ptiffs
    Rails.logger.info "************ parent_object.rb # sync_from_preservica_update_all_ptiffs +++ hits method *************"
    save! # save last update time
    reload # reload to get the upserted children
    child_objects.each do |child|
      path = Pathname.new(child.access_primary_path)
      Rails.logger.info "************ parent_object.rb # sync_from_preservica_update_all_ptiffs +++ sets path: #{child.access_primary_path} for child object: #{child.oid} *************"
      Rails.logger.info "************ parent_object.rb # sync_from_preservica_update_all_ptiffs +++ does the access primary image exist at that path? #{child.access_primary_exists?} *************"
      file_size = File.exist?(path) ? File.size(path) : 0
      GeneratePtiffJob.set(queue: :large_ptiff).perform_later(child, current_batch_process) if file_size > FIVE_HUNDRED_MB
      GeneratePtiffJob.perform_later(child, current_batch_process) if file_size <= FIVE_HUNDRED_MB
    end
  end

  def found_in_preservica(local_checksum, preservica_children_hash)
    preservica_children_hash.any? do |_, value|
      value[:checksum]&.downcase == local_checksum&.downcase
    end
  end

  def check_for_sha512_checksum
    child_objects.each do |co|
      if co.access_primary_exists?
        co.sha512_checksum = co.access_sha512_checksum
        co.save!
      else
        processing_event("Access primary original image not found for Child OID: #{co.oid} at expected location: #{co.access_primary_path}.")
      end
    end
  end

  def array_of_child_hashes_from_mets
    return unless current_batch_process&.mets_doc
    current_batch_process.mets_doc.combined.map { |child_hash| child_hash.select { |k| k != :thumbnail_flag && k != :child_uuid && k != :physical_id && k != :logical_id } }
  end

  def array_preservica_hashes_from_mets
    return unless current_batch_process&.mets_doc && current_batch_process.mets_doc.parent_uuid.present?
    current_batch_process.mets_doc.combined.map do |child_hash|
      { parent_oid: oid,
        preservica_id: current_batch_process.mets_doc.parent_uuid,
        batch_process_id: current_batch_process.id,
        ingest_time: Time.current,
        child_oid: child_hash[:oid],
        preservica_child_id: child_hash[:child_uuid] }
    end
  end

  def array_of_child_hashes
    return unless ladybird_json
    if parent_model == "simple"
      raise "Can not import a Parent as simple if it has Children" if ladybird_json["children"].present?
      array_of_child_hashes_for_simple
    else
      Array(ladybird_json["children"]).map.with_index(1) do |child_record, index|
        {
          oid: child_record["oid"],
          # Ladybird has only one field for both order label (7v, etc.), and descriptive captions ("Mozart at the Keyboard")
          # For the first iteration we will map this field to label
          label: child_record["caption"],
          caption: child_record["title"]&.first,
          order: index,
          parent_object_oid: oid
        }
      end
    end
  end

  def array_of_child_hashes_for_simple
    new_oid = process_simple_object
    [{
      oid: new_oid,
      original_oid: oid,
      label: ladybird_json['title'][0],
      order: 1,
      parent_object_oid: oid
    }]
  end

  # rubocop:disable Metrics/MethodLength
  # Mint new oid for child, rename access primary tif to the new oid filename
  def process_simple_object
    image_mount = ENV['ACCESS_PRIMARY_MOUNT'] || "data"
    new_oid = OidMinterService.generate_oids(1)[0]
    pairtree_path = Partridge::Pairtree.oid_to_pairtree(oid)
    new_pairtree_path = Partridge::Pairtree.oid_to_pairtree(new_oid)

    if image_mount == "s3"
      ## should we move the file on S3? Probably not.  Image mount is s3 only in dev environments.
      ## S3Service.move_image(File.join(pairtree_path, "#{oid}.tif"), File.join(new_pairtree_path, "#{new_oid}.tif"))
    else
      begin
        directory = format("%02d", pairtree_path.first)
        parent_access_primary_path = File.join(image_mount, directory, pairtree_path, "#{oid}.tif")

        new_directory = format("%02d", new_pairtree_path.first)
        FileUtils.mkdir_p(File.join(image_mount, new_directory, new_pairtree_path))
        child_access_primary_path = File.join(image_mount, new_directory, new_pairtree_path, "#{new_oid}.tif")

        FileUtils.move parent_access_primary_path, child_access_primary_path
      rescue => e
        processing_event("Moving parent access primary to child failed: #{e}", "failed")
        Rails.logger.error("Unable to rename simple parent access primary for parent_oid: #{oid} and new child: #{new_oid}: #{e}")
      end
    end

    new_oid
  end
  # rubocop:enable Metrics/MethodLength

  def assign_dependent_objects(json = authoritative_json)
    return unless json
    metadata_source = authoritative_metadata_source&.metadata_cloud_name
    dep_objs = []
    DependentObject.delete(dependent_objects)
    Array(json["dependentUris"])&.each do |uri|
      dep_objs << DependentObject.create(
        dependent_uri: uri,
        metadata_source: metadata_source,
        parent_object_id: oid
      )
    end
    self.dependent_objects = dep_objs
  end

  # Fetches the record from the authoritative_metadata_source
  # rubocop:disable Metrics/MethodLength
  # rubocop:disable Metrics/AbcSize
  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity
  def default_fetch(_current_batch_process = current_batch_process, _current_batch_connection = current_batch_connection)
    # Skip metadata fetch for Sierra and ILS (Voyager)
    if ["sierra", "ils"].include?(authoritative_metadata_source&.metadata_cloud_name)
      processing_event("Metadata fetch skipped for #{authoritative_metadata_source.metadata_cloud_name} data source", "metadata-fetch-skipped")
      return true
    end

    fetch_results = case authoritative_metadata_source&.metadata_cloud_name
                    when "ladybird"
                      unless Rails.env.test?
                        processing_event("Metadata fetch skipped for Ladybird data source. Ladybird is not available as a metadata source in this environment.", "metadata-fetch-skipped")
                        return true
                      end
                      self.ladybird_json = MetadataSource.find_by(metadata_cloud_name: "ladybird").fetch_record(self)
                    when "alma"
                      self.alma_json = MetadataSource.find_by(metadata_cloud_name: "alma").fetch_record(self)
                    when "aspace"
                      self.ladybird_json = MetadataSource.find_by(metadata_cloud_name: "ladybird").fetch_record(self) if Rails.env.test? && !aspace_uri.present?
                      begin
                        self.aspace_json = MetadataSource.find_by(metadata_cloud_name: "aspace").fetch_record(self)
                      rescue MetadataSource::MetadataCloudNotFoundError
                        processing_event("Marking #{oid} private because Archives Space record is not found.", "metadata-fetched")
                        force_private
                        false
                      rescue MetadataSource::MetadataCloudUnpublishedError
                        processing_event("Marking #{oid} private because Archives Space record is unpublished.", "metadata-fetched")
                        force_private
                        false
                      end
                    end
    if fetch_results
      assign_dependent_objects
      assign_values
      processing_event("Metadata has been fetched", "metadata-fetched")
    end
    fetch_results
  end
  # rubocop:enable Metrics/MethodLength
  # rubocop:enable Metrics/AbcSize
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  def force_private
    self.visibility = "Private"
    save!
    solr_index
  end

  # Currently we run this job if the record is new and ladybird json wasn't passed in from create
  # OR if the authoritative metaadata source changes
  # OR if the metadata_update accessor is set
  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity
  def setup_metadata_job(current_batch_connection = self.current_batch_connection)
    if (created_at_previously_changed? && ladybird_json.blank?) ||
       previous_changes["authoritative_metadata_source_id"].present? ||
       metadata_update.present?
      current_batch_connection&.save! unless current_batch_connection&.persisted?
      SetupMetadataJob.perform_later(self, current_batch_process, current_batch_connection)
      processing_event("Processing has been queued", "processing-queued")
    end
  end
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  def authoritative_json
    json_for(authoritative_metadata_source.metadata_cloud_name)
  end

  def assign_values
    self.call_number = authoritative_json["callNumber"].is_a?(Array) ? authoritative_json["callNumber"].first : authoritative_json["callNumber"]
    self.container_grouping = authoritative_json["containerGrouping"].is_a?(Array) ? authoritative_json["containerGrouping"].first : authoritative_json["containerGrouping"]
    self.visibility = visibility_was if visibility_was == 'Open with Permission'
    self.permission_set_id = permission_set_id_was if visibility_was == 'Open with Permission'
  end

  def add_media_type(url)
    return "#{url}&mediaType=json" if url.include?("?")
    "#{url}?mediaType=json"
  end

  def metadata_cloud_url
    case source_name
    when "ladybird"
      add_media_type ladybird_cloud_url
    when "ils"
      add_media_type voyager_cloud_url
    when "aspace"
      add_media_type aspace_cloud_url
    when "sierra"
      add_media_type sierra_cloud_url
    when "alma"
      add_media_type alma_cloud_url
    else
      raise StandardError, "Unexpected metadata cloud name: #{authoritative_metadata_source.metadata_cloud_name}"
    end
  rescue
    nil
  end

  def json_for(source_name)
    case source_name
    when "ladybird"
      ladybird_json
    when "ils"
      voyager_json
    when "aspace"
      aspace_json
    when "sierra"
      sierra_json
    when "alma"
      alma_json
    else
      raise StandardError, "Unexpected metadata cloud name: #{authoritative_metadata_source.metadata_cloud_name}"
    end
  end

  # Takes a JSON record from the MetadataCloud and saves the Ladybird-specific info to the DB
  def ladybird_json=(lb_record)
    super(lb_record)
    return lb_record if lb_record.blank?
    self.last_ladybird_update = DateTime.current
    return unless use_ladybird
    self.bib = lb_record["orbisBibId"]
    self.barcode = lb_record["orbisBarcode"]
    self.aspace_uri = lb_record["archiveSpaceUri"]
    self.visibility = lb_record["itemPermission"].nil? ? "Private" : lb_record["itemPermission"]
    self.rights_statement = Array(lb_record["rights"])&.join("\n")
    self.extent_of_digitization = normalize_extent_of_digitization
    self.project_identifier = lb_record["projectId"]
    self.use_ladybird = false
  end

  def normalize_extent_of_digitization
    extent_from_ladybird = ladybird_json&.[]("extentOfDigitization")&.first
    return unless extent_from_ladybird
    if extent_from_ladybird.start_with?("Comp")
      "Completely digitized"
    elsif extent_from_ladybird.start_with?("Part")
      "Partially digitized"
    end
  end

  def voyager_json=(v_record)
    super(v_record)
    return v_record if v_record.blank?
    self.holding = v_record["holdingId"].to_s unless v_record["holdingId"].to_i.zero?
    self.item = v_record["itemId"].to_s unless v_record["itemId"].to_i.zero?
    self.last_id_update = DateTime.current
    self.last_voyager_update = DateTime.current
  end

  def aspace_json=(a_record)
    super(a_record)
    self.last_aspace_update = DateTime.current if a_record.present?
    self.bib = a_record["orbisBibId"]
    self.barcode = a_record["orbisBarcode"]
  end

  def sierra_json=(s_record)
    super(s_record)
    return s_record if s_record.blank?
    self.item = s_record["itemId"].to_s unless s_record["itemId"].to_i.zero?
    self.last_id_update = DateTime.current
    self.bib = s_record["bibId"].to_s
    self.last_sierra_update = DateTime.current
  end

  def alma_json=(a_record)
    super(a_record)
    return a_record if a_record.blank?
    self.mms_id = a_record["mmsId"]
    self.alma_item = a_record["pid"]
    self.alma_holding = a_record["holdingId"]
    self.barcode = a_record['barcode']
    self.last_alma_update = DateTime.current
  end

  def ladybird_cloud_url
    "https://#{MetadataSource.metadata_cloud_host}/metadatacloud/api/#{MetadataSource.metadata_cloud_version}/ladybird/oid/#{oid}?include-children=1"
  end

  def sierra_cloud_url
    raise StandardError, "Bib id required to build Sierra url" unless bib.present?
    identifier_block = if barcode.present?
                         "/barcode/#{barcode}?bib=#{bib}"
                       elsif item.present?
                         "/item/#{item}?bib=#{bib}"
                       else
                         "/bib/#{bib}"
                       end
    "https://#{MetadataSource.metadata_cloud_host}/metadatacloud/api/#{MetadataSource.metadata_cloud_version}/sierra#{identifier_block}"
  end

  # rubocop:disable Metrics/PerceivedComplexity
  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/MethodLength
  # rubocop:disable Metrics/AbcSize
  def alma_cloud_url
    raise StandardError, "Alma item, Alma holding, Alma barcode, or Alma MMS ID is required to build Alma url" unless alma_item.present? || alma_holding.present? || barcode.present? || mms_id.present?
    identifier_block = if mms_id.present?
                         if alma_item.present?
                           "/item/#{alma_item}.json?bib=#{mms_id}"
                         elsif barcode.present?
                           "/barcode/#{barcode}.json?bib=#{mms_id}"
                         elsif alma_holding.present?
                           "/holding/#{alma_holding}.json?bib=#{mms_id}"
                         else
                           "/bib/#{mms_id}.json"
                         end
                       elsif alma_item.present?
                         "/item/#{alma_item}"
                       elsif barcode.present?
                         "/barcode/#{barcode}"
                       elsif alma_holding.present?
                         "/holding/#{alma_holding}"
                       end
    "https://#{MetadataSource.metadata_cloud_host}/metadatacloud/api/#{MetadataSource.metadata_cloud_version}/alma#{identifier_block}"
  end
  # rubocop:enable Metrics/PerceivedComplexity
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/MethodLength
  # rubocop:enable Metrics/AbcSize

  def voyager_cloud_url
    raise StandardError, "Bib id required to build Voyager url" unless bib.present?
    identifier_block = if barcode.present?
                         "/barcode/#{barcode}?bib=#{bib}"
                       elsif item.present?
                         "/item/#{item}?bib=#{bib}"
                       elsif holding.present?
                         "/holding/#{holding}?bib=#{bib}"
                       else
                         "/bib/#{bib}"
                       end
    "https://#{MetadataSource.metadata_cloud_host}/metadatacloud/api/#{MetadataSource.metadata_cloud_version}/ils#{identifier_block}"
  end

  def aspace_cloud_url
    raise StandardError, "ArchivesSpace uri required to build ArchivesSpace url" unless aspace_uri.present?
    "https://#{MetadataSource.metadata_cloud_host}/metadatacloud/api/#{MetadataSource.metadata_cloud_version}/aspace#{aspace_uri}"
  end

  def source_name=(metadata_source)
    self.authoritative_metadata_source = MetadataSource.find_by(metadata_cloud_name: metadata_source)
  end

  def source_name
    authoritative_metadata_source&.metadata_cloud_name
  end

  def iiif_presentation
    @iiif_presentation ||= IiifPresentationV3.new(self)
  end

  def iiif_manifest
    return @iiif_manifest if @iiif_manifest
    @iiif_manifest = @iiif_presentation.manifest if iiif_presentation.valid?
  end

  def manifest_completed?
    ready_for_manifest? && iiif_presentation.valid? && S3Service.s3_exists?(iiif_presentation.manifest_path, ENV['SAMPLE_BUCKET'])
  end

  def needs_a_manifest?
    if ready_for_manifest? && generate_manifest
      updated_rows = ParentObject.default_scoped.where(oid: oid, generate_manifest: true).update_all(generate_manifest: false) # rubocop:disable Rails/SkipsModelValidations
      self.generate_manifest = false
      return updated_rows == 1
    end
    false
  end

  def ready_for_manifest?
    # returns false if any child objects have a width of nil
    !child_objects.pluck(:width).include?(nil)
  end

  def representative_child
    @representative_child = (child_objects.find_by(oid: representative_child_oid) if representative_child_oid)
    @representative_child ||= child_objects&.first
  end

  def representative_thumbnail_url
    representative_child&.thumbnail_url
  end

  def child_captions
    child_objects.map { |child| child.caption.present? ? "#{child.oid}: #{child.caption}" : nil }.compact
  end

  def child_labels
    child_objects.map(&:label).compact
  end

  def child_oids
    child_objects.map(&:oid)
  end

  def related_resource_online_links(_json = authoritative_json)
    extract_links_with_labels("relatedResourceOnline", [])
  end

  def related_version_online_links(_json = authoritative_json)
    ils_filters = %w[brbl-archive.library.yale.edu
                     divinity-adhoc.library.yale.edu/FosterPapers digital.library.yale.edu
                     beinecke.library.yale.edu beinecke1.library.yale.edu collections.library.yale.edu
                     hdl.handle.net/10079/digcoll/]
    extract_links_with_labels("relatedVersionOnline", ils_filters)
  end

  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity
  def extract_links_with_labels(field_name, filters = [], json = authoritative_json)
    return nil unless json && json[field_name].present?
    links_and_text = json[field_name]

    links = links_and_text.map do |value|
      link_part = value.split('|')
      next unless link_part.count <= 2
      urls = link_part.select { |s| s.start_with? 'http' }
      labels = link_part.select { |s| !s.start_with? 'http' }
      next unless urls.count == 1
      ils_filters = filters.any? do |ils|
        urls[0].include?(ils)
      end
      return nil if ils_filters
      label = labels[0] || urls[0]
      ActionController::Base.helpers.sanitize("<a href='#{urls[0]}'>#{label}</a>", tags: ["a", "i", "b"], attributes: %w[href])
    end.compact
    return nil if links.empty?
    links
  end
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  def extract_container_information(json = authoritative_json)
    return nil unless json
    return json["containerGrouping"] unless json["containerGrouping"].nil? || json["containerGrouping"].empty?
    return [(json["box"] && (json['box']).to_s), (json["folder"] && (json['folder']).to_s)].join(", ") if json["box"] || json["folder"]
    json["volumeEnumeration"]
  end

  def gather_technical_image_metadata
    child_objects.each(&:save_image_metadata)
  end

  def dl_show_url
    base = ENV['BLACKLIGHT_BASE_URL'] || 'http://localhost:3000'
    "#{base}/catalog/#{oid}"
  end

  def batch_connections_for(batch_process)
    batch_connections.where(batch_process: batch_process)
  end

  def full_text?
    return false unless child_objects.any?

    %w[Partial Yes].include? extent_of_full_text
  end

  # The most recent time text was uploaded for any of this parent's children.
  def last_fulltext_update
    child_objects.maximum(:last_fulltext_update)
  end

  # rubocop:disable Metrics/PerceivedComplexity
  def update_fulltext
    self.extent_of_full_text = "Yes"
    children_with_ft = false
    children_without_ft = false
    child_objects.each do |child_object|
      child_object.processing_event("Child #{child_object.oid} is being processed", 'processing-queued')
      child_object.full_text = ChildObject.remote_ocr_exists?(child_object.oid)
      if child_object.full_text
        children_with_ft = true
      else
        children_without_ft = true
      end
      child_object.extent_of_full_text = child_object.full_text == true ? "Yes" : "No"
      child_object.save!
      child_object.processing_event("Child #{child_object.oid} has been updated: #{child_object.full_text ? 'YES' : 'NO'}", 'update-complete')
    end
    self.extent_of_full_text = "Partial" if children_with_ft && children_without_ft # if some children have full text and others dont
    self.extent_of_full_text = "None" unless children_with_ft # if none of children have full_text
    save!
  end
  # rubocop:enable Metrics/PerceivedComplexity

  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity
  def should_index?
    return false if redirect_to.blank? && (child_object_count&.zero? || child_objects.empty?)
    ['Public', 'Redirect', 'Yale Community Only', 'Open with Permission'].include?(visibility) || redirect_to.present?
  end
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  def should_create_manifest_and_pdf?
    !redirect_to.present?
  end

  def validate_sensitive_materials
    return if sensitive_materials.blank? || sensitive_materials == 'Yes' || sensitive_materials == 'No'
    errors.add(:sensitive_materials, "must be 'Yes' or 'No'")
  end
end
