# frozen_string_literal: true

class CreateFulltextVersions < ActiveRecord::Migration[7.2]
  def change
    create_table :fulltext_versions do |t|
      t.bigint :child_object_oid, null: false
      t.string :fulltext_origin
      t.text :fulltext_file_note
      t.references :added_by, foreign_key: { to_table: :users }
      t.datetime :replaced_at
      t.timestamps
    end
    add_index :fulltext_versions, :child_object_oid
    # Children are sometimes deleted without callbacks, so let the database remove their versions too.
    add_foreign_key :fulltext_versions, :child_objects, column: :child_object_oid, primary_key: :oid, on_delete: :cascade
  end
end
