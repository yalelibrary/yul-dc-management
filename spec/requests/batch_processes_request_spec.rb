# frozen_string_literal: true

require 'rails_helper'

RSpec.describe "BatchProcesses", type: :request, prep_metadata_sources: true do
  let(:user) { FactoryBot.create(:user) }
  let(:sysadmin_user) { FactoryBot.create(:sysadmin_user, uid: 'sysadminsmith2530') }
  let(:admin_set) { FactoryBot.create(:admin_set) }
  let(:admin_set_2) { FactoryBot.create(:admin_set, key: 'brbl') }
  let(:parent_object) { FactoryBot.create(:parent_object, oid: "2002826", visibility: "Public", admin_set_id: admin_set_2.id) }
  let(:parent_object_2) { FactoryBot.create(:parent_object, oid: "200300", visibility: "Private", admin_set_id: admin_set_2.id) }

  before do
    login_as user
  end

  describe "GET /new" do
    it "returns http success" do
      get "/batch_processes/new"
      expect(response).to have_http_status(:success)
    end
  end

  describe "GET /download with XML" do
    let(:batch_process_xml) do
      FactoryBot.create(
        :batch_process,
        user: user,
        mets_xml: File.open(fixture_paths[0] + '/goobi/metadata/16172421/meta.xml').read,
        file_name: "meta.xml"
      )
    end
    it "returns http success" do
      admin_set
      get "/batch_processes/#{batch_process_xml.id}/download"
      expect(response).to have_http_status(:success)
      expect(response.content_type).to eq("application/xml")
    end
  end

  describe "GET /download with CSV" do
    let(:batch_process_csv) do
      FactoryBot.create(
        :batch_process,
        user: user,
        csv: File.open(fixture_paths[0] + '/csv/short_fixture_ids.csv').read,
        file_name: "short_fixture_ids.csv"
      )
    end
    it "returns http success" do
      get "/batch_processes/#{batch_process_csv.id}/download"
      expect(response).to have_http_status(:success)
      expect(response.content_type).to eq("text/csv; charset=utf-8")
    end
  end

  describe "GET /parent_object/[oid]" do
    let(:batch_process_csv) do
      FactoryBot.create(
        :batch_process,
        user: user,
        csv: File.open(fixture_paths[0] + '/csv/short_fixture_ids.csv').read,
        file_name: "short_fixture_ids.csv"
      )
    end

    it "returns http success" do
      get "/batch_processes/#{batch_process_csv.id}/parent_objects/2034600"
      expect(response).to have_http_status(:success)
    end
  end

  describe "POST /create" do
    context "with invalid parameters" do
      let(:file) { fixture_file_upload('csv/short_fixture_ids.csv', 'text/csv') }
      # This was previously stubbed in such a way that it would pass no matter what, which is not a
      # meaningful test. Marking pending until we can create a meaningful test
      xit "does not create a new BatchProcess" do
        expect do
          post batch_processes_url, params: {
            batch_process: {
              csv: file
            }
          }
        end.to change(BatchProcess, :count).by(0)
        expect(response).to be_successful
        expect(response).not_to redirect_to(batch_processes_path)
      end
    end

    context "with a sidecar file ingest zip" do
      let(:file) { fixture_file_upload(Rails.root.join('spec', 'fixtures', 'sidecar', 'sidecar_valid.zip'), 'application/zip') }

      before do
        stub_request(:put, %r{/batch/sidecar/\d+/sidecar_valid\.zip}).to_return(status: 200)
      end

      it "creates the batch process, stages the zip, and enqueues the ingest job" do
        expect(SidecarFileIngestJob).to receive(:perform_later).with(an_instance_of(BatchProcess))
        expect do
          post batch_processes_url, params: { batch_process: { file: file, batch_action: 'sidecar file ingest' } }
        end.to change(BatchProcess, :count).by(1)
        expect(response).to redirect_to(batch_processes_path)
        expect(BatchProcess.last.file_name).to eq 'sidecar_valid.zip'
        expect(a_request(:put, %r{/batch/sidecar/#{BatchProcess.last.id}/sidecar_valid\.zip})).to have_been_made.once
      end
    end
  end

  describe "POST /trigger_mets_scan" do
    context "logged in with sysadmin" do
      let(:user) { FactoryBot.create(:sysadmin_user) }
      before do
        login_as user
      end

      it "returns http success" do
        post trigger_mets_scan_batch_processes_url
        expect(response).to redirect_to(batch_processes_path)
      end
    end

    context "logged in without sysadmin" do
      let(:user) { FactoryBot.create(:user) }
      before do
        login_as user
      end

      it "returns http unauthorized" do
        post trigger_mets_scan_batch_processes_url
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe "DELETE /delete_parent_object" do
    around do |example|
      original_metadata_sample_bucket = ENV['SAMPLE_BUCKET']
      original_image_bucket = ENV["S3_SOURCE_BUCKET_NAME"]
      original_path_ocr = ENV['OCR_DOWNLOAD_BUCKET']
      ENV['SAMPLE_BUCKET'] = "yul-test-samples"
      ENV["S3_SOURCE_BUCKET_NAME"] = "yale-test-image-samples"
      ENV['OCR_DOWNLOAD_BUCKET'] = "yul-dc-ocr-test"
      example.run
      ENV['SAMPLE_BUCKET'] = original_metadata_sample_bucket
      ENV["S3_SOURCE_BUCKET_NAME"] = original_image_bucket
      ENV['OCR_DOWNLOAD_BUCKET'] = original_path_ocr
    end

    context "logged in with edit permission" do
      let(:user) { FactoryBot.create(:user) }
      let(:admin_set) { FactoryBot.create(:admin_set, key: 'brbl', label: 'brbl') }
      let(:parent_object) { FactoryBot.create(:parent_object, oid: "16854285", admin_set_id: admin_set.id, authoritative_metadata_source_id: MetadataSource.first.id) }
      before do
        login_as user
        user.add_role(:editor, admin_set)
        stub_request(:delete, "https://yale-test-image-samples.s3.amazonaws.com/pdfs/85/16/85/42/85/16854285.pdf")
          .to_return(status: 200, headers: {})
        allow(S3Service).to receive(:download).and_return(File.read(fixture_paths[0] + "/ladybird/16854285.json"))
      end

      it "delete the pdf but not delete the ptifs" do
        delete parent_object_url(parent_object)
        expect(response).to have_http_status(:redirect)
      end
    end

    context "logged in without edit permission" do
      let(:admin_user) { FactoryBot.create(:sysadmin_user) }
      let(:admin_set) { FactoryBot.create(:admin_set, key: 'brbl', label: 'brbl') }
      let(:parent_object) { FactoryBot.create(:parent_object, oid: "16854285", admin_set_id: admin_set.id) }
      before do
        login_as admin_user
        admin_user.remove_role(:editor)
        stub_request(:delete, "https://yale-test-image-samples.s3.amazonaws.com/pdfs/85/16/85/42/85/16854285.pdf")
          .to_return(status: 401, headers: {})
        allow(S3Service).to receive(:download).and_return(File.read(fixture_paths[0] + "/ladybird/16854285.json"))
      end

      it "returns http unauthorized" do
        delete parent_object_url(parent_object)
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe "GET /download_template" do
    let(:user) { FactoryBot.create(:user) }
    before do
      login_as user
    end

    # rubocop:disable Layout/LineLength
    it "downloads template for parent objects" do
      get download_template_batch_processes_url(batch_action: "create parent objects")
      expect(response).to have_http_status(:success)
      expect(response.content_type).to eq("text/csv; charset=utf-8")
      expect(response.body.to_s).to eq("\xEF\xBB\xBFoid,admin_set,source,aspace_uri,mms_id,alma_holding,alma_item,bib,holding,item,barcode,visibility,permission_set_key,digital_object_source,preservica_uri,preservica_representation_type,extent_of_digitization,digitization_note,digitization_funding_source,sensitive_materials,rights_statement,viewing_direction,display_layout\n")
    end
    # rubocop:enable Layout/LineLength

    it "downloads template for delete child objects" do
      get download_template_batch_processes_url(batch_action: "delete child objects")
      expect(response).to have_http_status(:success)
      expect(response.content_type).to eq("text/csv; charset=utf-8")
      expect(response.body.to_s).to eq("\xEF\xBB\xBFoid,admin_set,action")
    end

    it "downloads template for reassociate" do
      get download_template_batch_processes_url(batch_action: "reassociate child oids")
      expect(response).to have_http_status(:success)
      expect(response.content_type).to eq("text/csv; charset=utf-8")
      expect(response.body).to match("\xEF\xBB\xBFchild_oid,parent_oid,order,label,caption,viewing_hint")
    end

    it "downloads template for child object checksum" do
      get download_template_batch_processes_url(batch_action: "update child objects checksum")
      expect(response).to have_http_status(:success)
      expect(response.content_type).to eq("text/csv; charset=utf-8")
      expect(response.body).to match("\xEF\xBB\xBFoid,sha512,sha256,sha1,md5")
    end

    xit "downloads template for sidecar file ingest" do
      get download_template_batch_processes_url(batch_action: "sidecar file ingest")
      expect(response).to have_http_status(:success)
      expect(response.content_type).to eq("text/csv; charset=utf-8")
      expect(response.body).to match("\xEF\xBB\xBFoid,file_type,file_notes")
    end

    it "downloads template for update structure ranges" do
      get download_template_batch_processes_url(batch_action: "update structure ranges")
      expect(response).to have_http_status(:success)
      expect(response.content_type).to eq("text/csv; charset=utf-8")
      expect(response.body).to match("\xEF\xBB\xBFoid,child_oid,order_in_range,range_name,range_order")
    end
  end
end
