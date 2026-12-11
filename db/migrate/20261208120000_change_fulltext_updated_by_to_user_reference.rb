# frozen_string_literal: true

class ChangeFulltextUpdatedByToUserReference < ActiveRecord::Migration[7.2]
  def change
    remove_column :child_objects, :fulltext_updated_by, :string
    add_reference :child_objects, :fulltext_updated_by, foreign_key: { to_table: :users }
  end
end
