# frozen_string_literal: true

class AddTextUploadFieldsToChildObjects < ActiveRecord::Migration[7.2]
  def change
    add_column :child_objects, :fulltext_origin, :string
    add_column :child_objects, :fulltext_file_note, :text
    add_column :child_objects, :last_fulltext_update, :datetime
    add_column :child_objects, :fulltext_updated_by, :string
  end
end
