# frozen_string_literal: true

require 'rails_helper'

RSpec.describe "child_objects/show", type: :view, prep_metadata_sources: true do
  include Devise::Test::ControllerHelpers
  let(:parent_object) { FactoryBot.create(:parent_object, oid: "2004628") }

  before do
    stub_ptiffs
    stub_metadata_cloud("2004628")
    parent_object
    @child_object = assign(:child_object, ChildObject.create!(
                                            oid: 10,
                                            caption: "Caption",
                                            label: "1v",
                                            width: 2591,
                                            height: 4056,
                                            order: 4,
                                            parent_object_oid: "2004628",
                                            fulltext_file_note: "note",
                                            fulltext_origin: "origin",
                                            last_fulltext_update: "2026-12-08 22:52:52 UTC",
                                            full_text: true
                                          ))
  end

  it "renders attributes in <p>" do
    render
    expect(rendered).to match(/Oid/)
    expect(rendered).to match(/Caption/)
    expect(rendered).to match(/1v/)
    expect(rendered).to match(/2591/)
    expect(rendered).to match(/4056/)
    expect(rendered).to match(/4/)
    expect(rendered).to match(/note/)
    expect(rendered).to match(/origin/)
    expect(rendered).to match(/2026-12-08 22:52:52 UTC/)
    expect(rendered).to match(//)
    expect(rendered).to match(/Yes/)
  end

  it "links to the text versions page only when the child has uploaded text" do
    render
    expect(rendered).not_to include("View previous text versions")
    @child_object.fulltext_versions.create!(fulltext_origin: "uploaded")
    render
    expect(rendered).to have_link("View previous text versions", href: child_object_fulltext_versions_path(@child_object))
  end
end
