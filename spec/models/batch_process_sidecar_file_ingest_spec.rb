# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BatchProcess, type: :model, prep_metadata_sources: true do
  subject(:batch_process) { described_class.new(batch_action: 'sidecar file ingest', user: user) }
  let(:user) { FactoryBot.create(:user, uid: 'mk2525') }
  let(:admin_set) { FactoryBot.create(:admin_set) }
  let(:zip_upload) { sidecar_fixture('sidecar_valid.zip') }
  let(:parent_object) { FactoryBot.create(:parent_object, oid: 2_002_826, admin_set_id: admin_set.id) }
  let(:child_object) { FactoryBot.create(:child_object, oid: 10_736_292, parent_object: parent_object) }
  let(:child_object_2) { FactoryBot.create(:child_object, oid: 12, parent_object: parent_object) }
  let(:ocr_url) { ocr_url_for(10_736_292) }
  let(:ocr_url_2) { ocr_url_for(12) }

  def ocr_url_for(oid)
    "https://yul-dc-ocr-test.s3.amazonaws.com/fulltext/#{Partridge::Pairtree.oid_to_pairtree(oid)}/#{oid}.txt"
  end

  # Loads one of the sidecar zips in spec/fixtures/sidecar as an upload.
  def sidecar_fixture(name)
    Rack::Test::UploadedFile.new(Rails.root.join(fixture_paths[0], 'sidecar', name), 'application/zip')
  end

  around do |example|
    perform_enqueued_jobs do
      original_ocr_bucket = ENV['OCR_DOWNLOAD_BUCKET']
      ENV['OCR_DOWNLOAD_BUCKET'] = 'yul-dc-ocr-test'
      example.run
      ENV['OCR_DOWNLOAD_BUCKET'] = original_ocr_bucket
    end
  end

  before do
    stub_metadata_cloud('2002826')
    stub_ptiffs_and_manifests
    child_object
    child_object_2
    # The parent's other children (from its metadata) have no text.
    stub_request(:any, %r{yul-dc-ocr-test\.s3\.amazonaws\.com/fulltext/}).to_return(status: 404)
    stub_request(:put, %r{yul-dc-ocr-test\.s3\.amazonaws\.com/fulltext/}).to_return(status: 200)
    stub_full_text(10_736_292)
    stub_full_text(12)
  end

  it 'saves the zip on the batch process and reads the csv out of it' do
    batch_process.file = zip_upload
    expect(batch_process).to be_valid
    expect(batch_process.sidecar_zip).to eq File.binread(zip_upload.path)
    expect(batch_process.oids).to eq %w[2002826]
  end

  describe 'checking the zip before ingesting' do
    before { user.add_role(:editor, admin_set) }

    # Runs a fixture zip through the batch (jobs run inline) and returns the reasons of its failed batch events.
    def failures_for(fixture)
      batch = described_class.new(batch_action: 'sidecar file ingest', user: user)
      batch.file = sidecar_fixture(fixture)
      batch.save!
      batch.batch_ingest_events.where(status: 'failed').map(&:reason)
    end

    {
      'sidecar_blank_oid.zip' => ['Row [2]', :oid, 'a blank parent oid'],
      'sidecar_non_numeric_oid.zip' => ['Row [2]', :oid, 'a non-numeric parent oid'],
      'sidecar_unknown_parent.zip' => ['Row [2]', :oid, "a parent oid that doesn't exist"],
      'sidecar_blank_file_type.zip' => ['Row [2]', :file_type, 'a blank file_type'],
      'sidecar_invalid_file_type.zip' => ['Row [2]', :file_type, 'a file_type other than fulltext'],
      'sidecar_blank_note.zip' => ['Row [2]', :note, 'a fulltext row with a blank note'],
      'sidecar_missing_folder.zip' => ['Row [2]', :folders, 'a parent with no subfolder'],
      'sidecar_extra_folder.zip' => ['Folder not_a_parent', :folders, "a subfolder that isn't a parent in the spreadsheet"],
      'sidecar_empty_folder.zip' => ['Row [2]', :txt, 'an empty parent subfolder'],
      'sidecar_no_txt_files.zip' => ['Row [2]', :txt, 'a parent subfolder with no .txt files'],
      'sidecar_unknown_child.zip' => ['File 2002826/99999.txt', :child_oids, "a .txt file named with an oid that isn't the parent's child"],
      'sidecar_non_numeric_child.zip' => ['File 2002826/page_one.txt', :child_oids, "a .txt file that isn't named with an oid"]
    }.each do |fixture, (location, error, problem)|
      it "fails the batch for #{problem} (#{fixture})" do
        expect(failures_for(fixture)).to eq ["#{location}: #{SidecarFileValidation::SIDECAR_ERRORS[error]}"]
      end
    end

    context 'when every row has a different problem' do
      before do
        %w[2004548 2005512 2012036 2004549].each do |oid|
          stub_metadata_cloud(oid)
          FactoryBot.create(:parent_object, oid: oid, admin_set_id: admin_set.id)
        end
        FactoryBot.create(:child_object, oid: 555, parent_object: ParentObject.find(2_004_548))
      end

      it 'logs a failed batch event for each one' do
        expect(failures_for('sidecar_all_errors.zip')).to eq [
          "Row [2]: #{SidecarFileValidation::SIDECAR_ERRORS[:oid]}",
          "Row [3]: #{SidecarFileValidation::SIDECAR_ERRORS[:file_type]}",
          "Row [4]: #{SidecarFileValidation::SIDECAR_ERRORS[:note]}",
          "Row [5]: #{SidecarFileValidation::SIDECAR_ERRORS[:folders]}",
          "Row [6]: #{SidecarFileValidation::SIDECAR_ERRORS[:txt]}",
          "File 2004549/99999.txt: #{SidecarFileValidation::SIDECAR_ERRORS[:child_oids]}"
        ]
      end
    end
  end

  describe 'processing as a user with an editor role' do
    before do
      user.add_role(:editor, admin_set)
      batch_process.file = zip_upload
      batch_process.save!
    end

    it "uploads each child's text from the parent folder to the OCR bucket as text/plain" do
      expect(a_request(:put, ocr_url)
        .with(body: "Uploaded full text for child 10736292\n", headers: { 'Content-Type' => 'text/plain' })).to have_been_made.once
      expect(a_request(:put, ocr_url_2)
        .with(body: "Uploaded full text for child 12\n", headers: { 'Content-Type' => 'text/plain' })).to have_been_made.once
    end

    it "saves the row's text metadata to each child object" do
      [child_object, child_object_2].each do |child|
        child.reload
        expect(child.fulltext_origin).to eq 'uploaded'
        expect(child.fulltext_file_note).to eq 'Corrected OCR, Gemini 2.0'
        expect(child.last_fulltext_update).to be_within(1.minute).of(Time.current)
        expect(child.fulltext_updated_by).to eq user
      end
    end

    it 'records each upload as the active text version for the child' do
      version = child_object.fulltext_versions.sole
      expect(version).to have_attributes(fulltext_origin: 'uploaded', fulltext_file_note: 'Corrected OCR, Gemini 2.0', added_by: user, replaced_at: nil)
      expect(version.created_at).to eq child_object.reload.last_fulltext_update
    end

    it 'marks the previous version replaced when the text is uploaded again' do
      first_version = child_object.fulltext_versions.sole
      second_batch = described_class.new(batch_action: 'sidecar file ingest', user: user)
      second_batch.file = zip_upload
      second_batch.save!
      new_version = child_object.fulltext_versions.active.sole
      expect(first_version.reload.replaced_at).to eq new_version.created_at
      expect(child_object.fulltext_versions.count).to eq 2
    end

    it "indexes each child's Text Last Updated and Text Note so Blacklight can show them under the text" do
      child = child_object.reload
      solr_doc = parent_object.reload.child_object_to_solr_full_text(child, 'some text')
      expect(solr_doc[:child_fulltext_updated_dtsi]).to eq child.last_fulltext_update.utc.iso8601
      expect(solr_doc[:child_fulltext_note_ssi]).to eq 'Corrected OCR, Gemini 2.0'
    end

    # The parent's metadata gives it more children than the two in the zip, so only some have text.
    it "updates the parent's Full Text Available and Last Text Update" do
      parent_object.reload
      expect(parent_object.extent_of_full_text).to eq 'Partial'
      expect(parent_object.last_fulltext_update).to eq [child_object, child_object_2].map { |child| child.reload.last_fulltext_update }.max
    end

    it 'reindexes the parent in Solr so the new text is searchable' do
      expect_any_instance_of(ParentObject).to receive(:solr_index_job) # rubocop:disable RSpec/AnyInstance
      second_batch = described_class.new(batch_action: 'sidecar file ingest', user: user)
      second_batch.file = zip_upload
      second_batch.save!
    end

    it 'marks the processed parent complete for the batch' do
      expect(parent_object.reload.status_for_batch_process(batch_process)).to eq 'Complete'
    end
  end

  describe 'processing as a user without permission' do
    before do
      batch_process.file = zip_upload
      batch_process.save!
    end

    it 'does not upload text or update the child objects' do
      expect(a_request(:put, ocr_url)).not_to have_been_made
      expect(child_object.reload.fulltext_origin).to be_nil
      expect(batch_process.batch_ingest_events.map(&:reason)).to include(a_string_including('does not have permission to update Child: 10736292'))
    end
  end
end
