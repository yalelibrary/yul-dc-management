# frozen_string_literal: true

class AddSidecarZipToBatchProcesses < ActiveRecord::Migration[7.2]
  def change
    add_column :batch_processes, :sidecar_zip, :binary
  end
end
