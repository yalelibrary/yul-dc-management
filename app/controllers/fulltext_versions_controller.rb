# frozen_string_literal: true

class FulltextVersionsController < ApplicationController
  # Shows the history of uploaded full text files for one child object.
  def index
    @child_object = ChildObject.find(params[:child_object_id])
    authorize! :read, @child_object
    @fulltext_versions = @child_object.fulltext_versions.includes(:added_by).newest_first
    @active_version = @fulltext_versions.find { |version| version.replaced_at.nil? }
  end
end
