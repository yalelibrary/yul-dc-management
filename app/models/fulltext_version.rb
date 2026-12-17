# frozen_string_literal: true

# One uploaded full text file for a child object; the version with no replaced_at is the active one.
class FulltextVersion < ApplicationRecord
  belongs_to :child_object, foreign_key: 'child_object_oid', primary_key: 'oid'
  belongs_to :added_by, class_name: 'User', optional: true

  scope :active, -> { where(replaced_at: nil) }
  scope :newest_first, -> { order(created_at: :desc) }
end
