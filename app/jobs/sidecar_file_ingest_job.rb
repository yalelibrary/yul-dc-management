# frozen_string_literal: true

class SidecarFileIngestJob < ApplicationJob
  queue_as :default

  def default_priority
    60
  end

  def perform(batch_process)
    batch_process.sidecar_file_ingest
  rescue => e
    batch_process.batch_processing_event("Sidecar file ingest job failed: #{e.message}", "failed")
  end
end
