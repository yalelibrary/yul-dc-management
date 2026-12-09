# frozen_string_literal: true
require 'rails_helper'

RSpec.describe '/child_objects/:child_object_id/fulltext_versions', type: :request, prep_metadata_sources: true, prep_admin_sets: true do
  let(:admin_set) { AdminSet.find_by_key('brbl') }
  let(:parent_object) { FactoryBot.create(:parent_object, oid: 2_004_628, admin_set: admin_set) }
  let(:child_object) { FactoryBot.create(:child_object, oid: 10, parent_object: parent_object) }
  let(:uploader) { FactoryBot.create(:user, first_name: 'Management', last_name: 'User') }

  before do
    stub_metadata_cloud('2004628')
    stub_ptiffs_and_manifests
    child_object.fulltext_versions.create!(fulltext_origin: 'uploaded', fulltext_file_note: 'Uncorrected OCR, Gemini 2.0',
                                           added_by: uploader, created_at: Time.utc(2024, 12, 10, 16, 16, 10),
                                           replaced_at: Time.utc(2024, 12, 11, 18, 34, 54))
    child_object.fulltext_versions.create!(fulltext_origin: 'uploaded', fulltext_file_note: 'Corrected OCR, Gemini 2.0',
                                           added_by: uploader, created_at: Time.utc(2024, 12, 11, 18, 34, 54))
  end

  context 'as a user who can view the child' do
    before { login_as FactoryBot.create(:user) }

    it "shows the child's text versions newest first with the active one marked" do
      get child_object_fulltext_versions_path(child_object)
      expect(response).to be_successful
      expect(response.body).to include('Text Versions', 'Child oid:', 'Active Version:', '2024-12-11 18:34:54 UTC', 'Management User', 'Uploaded')
      expect(response.body.index('Corrected OCR, Gemini 2.0')).to be < response.body.index('Uncorrected OCR, Gemini 2.0')
      expect(response.body).to include('ACTIVE')
      expect(response.body).to include(child_object_path(child_object))
    end
  end

  context 'as a user without access to the child' do
    before { login_as FactoryBot.create(:user).tap { |u| u.remove_role(:editor, admin_set) } }

    it 'does not show the versions' do
      get child_object_fulltext_versions_path(child_object)
      expect(response).to have_http_status(:unauthorized)
      expect(response.body).not_to include('Corrected OCR')
    end
  end
end
