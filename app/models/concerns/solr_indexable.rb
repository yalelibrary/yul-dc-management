# frozen_string_literal: true

module SolrIndexable
  extend ActiveSupport::Concern
  class_methods do
    def solr_index
      SolrReindexAllJob.perform_later
    end
  end

  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity
  def solr_index
    begin
      if self&.should_index?
        if self&.redirect_to.present?
          indexable = to_solr
        else
          indexable, child_solr_documents = to_solr_full_text
        end
        return unless indexable.present?
        solr = SolrService.connection
        solr.add([indexable])
        solr.add(child_solr_documents) unless child_solr_documents.nil?
        result = solr.commit
        if result&.[]("responseHeader")&.[]("status")&.zero?
          processing_event("Solr index updated", "solr-indexed")
        else
          processing_event("Solr index after manifest generation failed", "failed")
        end
      else
        result = solr_delete
        processing_event("Solr record deleted", "solr-indexed")
      end
      digital_object_check
      mc_activity_stream_check
    rescue => e
      processing_event("Solr indexing failed due to #{e.message}", "failed")
      raise # this reraises the error after we document it
    end
    result
  end
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  def solr_delete
    solr = SolrService.connection
    solr.delete_by_id(oid.to_s)
    solr.delete_by_query("parent_ssi:#{oid}")
    solr.commit
  end

  def solr_index_job
    current_batch_connection&.save!
    return unless queued_solr_index_jobs.empty?
    if full_text?
      SolrIndexJob.set(queue: :intensive_solr_index).perform_later(self, current_batch_process, current_batch_connection)
    else
      SolrIndexJob.perform_later(self, current_batch_process, current_batch_connection)
    end
  end

  def extract_creator(json_to_index)
    all_creators = []
    [json_to_index["creator"], json_to_index["ancestorCreator"]].compact.each { |creator| all_creators += creator }
    all_creators.uniq
  end

  def from_the_collections(json_to_index)
    from_the_collections = json_to_index["ancestorCreator"]
    from_the_collections -= json_to_index["creator"] if from_the_collections.present? && json_to_index["creator"].present?
    from_the_collections&.uniq
  end

  # Putting this here since it uses from_the_collection from this concern
  def all_creators
    return unless authoritative_json
    all_creators = authoritative_json["creator"] || []
    all_creators += from_the_collections(authoritative_json)&.map { |v| "<i>From the Collection:</i> #{v}" } || []
    all_creators.presence
  end

  def all_contributors
    return unless authoritative_json
    contributors = authoritative_json["contributor"] || []
    if authoritative_json["source"] == "aspace"
      contributors&.map { |v| "<i>From the Collection:</i> #{v}" } || []
    else
      contributors.presence
    end
  end

  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity
  def to_solr(json_to_index = nil)
    if redirect_to.present?
      {
        id: self&.oid,
        visibility_ssi: "Redirect",
        redirect_to_tesi: self&.redirect_to
      }
    else
      json_to_index ||= authoritative_json
      return nil if json_to_index.blank? || !manifest_completed?
      {
        # example_suffix: json_to_index[""],
        id: oid.to_s,
        abstract_tesim: json_to_index["abstract"],
        accessionNumber_ssi: json_to_index["accessionNumber"],
        accessRestrictions_tesim: json_to_index["accessRestrictions"],
        acquisitionSource_tesim: json_to_index["acquisitionSource"],
        almaHolding_ssi: json_to_index["holdingId"],
        almaItem_ssi: json_to_index["pid"],
        alternativeTitle_tesim: json_to_index["alternativeTitle"],
        alternativeTitleDisplay_tesim: json_to_index["alternativeTitleDisplay"],
        ancestorDisplayStrings_tesim: json_to_index["ancestorDisplayStrings"],
        # collectionCreator name in mdc is ancestorCreator
        collectionCreators_ssim: from_the_collections(json_to_index),
        ancestorTitles_tesim: generate_ancestor_title(json_to_index["ancestorTitles"]),
        ancestor_titles_hierarchy_ssim: ancestor_structure(generate_ancestor_title(json_to_index["ancestorTitles"])),
        archivalSort_ssi: json_to_index["archivalSort"],
        archiveSpaceUri_ssi: aspace_uri,
        box_ssim: extract_container_information(json_to_index),
        callNumber_ssim: json_to_index["callNumber"],
        callNumber_tesim: json_to_index["callNumber"],
        callNumberWithPublicNote_ssim: json_to_index["source"] == "sierra" ? json_to_index["callNumberWithPublicNote"] : nil,
        callNumberWithPublicNote_tsim: json_to_index["source"] == "sierra" ? json_to_index["callNumberWithPublicNote"] : nil,
        bindingInfo_tesim: json_to_index["bindingInfo"],
        caption_tesim: child_captions,
        child_oids_ssim: child_oids,
        collection_title_ssi: json_to_index["ancestorTitles"]&.[](-2),
        collectionId_ssim: json_to_index["collectionId"],
        collectionId_tesim: json_to_index["collectionId"],
        containerGrouping_ssim: extract_container_information(json_to_index),
        containerGrouping_tesim: extract_container_information(json_to_index),
        contents_tesim: json_to_index["contents"],
        copyDescription_tesim: json_to_index["copyDescription"],
        contributor_tsim: json_to_index["contributor"],
        contributorDisplay_tsim: json_to_index["contributorDisplay"],
        coordinates_ssim: json_to_index["coordinate"],
        coordinateDisplay_ssim: json_to_index["coordinateDisplay"].presence || json_to_index["coordinate"],
        copyrightDate_ssim: json_to_index["copyrightDate"],
        creator_ssim: extract_creator(json_to_index),
        creator_tesim: extract_creator(json_to_index),
        creatorDisplay_tsim: json_to_index["creatorDisplay"],
        creationPlace_ssim: json_to_index["creationPlace"],
        creationPlace_tesim: json_to_index["creationPlace"],
        date_ssim: json_to_index["date"],
        dateDepicted_ssim: json_to_index["dateDepicted"],
        year_isim: expand_date_structured(json_to_index["dateStructured"]),
        dateStructured_ssim: json_to_index["dateStructured"],
        dependentUris_ssim: json_to_index["dependentUris"],
        description_tesim: json_to_index["description"],
        digital_ssim: json_to_index["digital"],
        digitization_note_tesi: generate_digitization_note(json_to_index["digitization_note"]),
        digitization_funding_source_tesi: generate_digitization_funding_source(json_to_index["digitization_funding_source"]),
        edition_ssim: json_to_index["edition"],
        extent_ssim: json_to_index["extent"],
        extentOfDigitization_ssim: extent_of_digitization_text,
        findingAid_ssim: json_to_index["findingAid"],
        folder_ssim: json_to_index["folder"],
        format: json_to_index["format"],
        format_tesim: json_to_index["format"],
        genre_ssim: json_to_index["genre"],
        genre_tesim: json_to_index["genre"],
        geoSubject_ssim: json_to_index["geoSubject"],
        hashed_id_ssi: generate_hash,
        has_fulltext_ssi: extent_of_full_text,
        identifierMfhd_ssim: json_to_index["identifierMfhd"],
        imageCount_isi: child_object_count,
        indexedBy_tsim: json_to_index["indexedBy"],
        label_tesim: child_labels,
        language_ssim: json_to_index["language"],
        languageCode_ssim: json_to_index["languageCode"],
        localRecordNumber_ssim: json_to_index["localRecordNumber"],
        material_tesim: json_to_index["material"],
        mmsId_ssi: json_to_index["mmsId"],
        number_of_pages_ss: json_to_index["numberOfPages"],
        oid_ssi: oid,
        orbisBarcode_ssi: barcode,
        orbisBibId_ssi: generate_orbis_id(bib),
        partOf_tesim: json_to_index["partOf"],
        preferredCitation_tesim: json_to_index["preferredCitation"],
        project_identifier_tesi: generate_pid(json_to_index["project_identifier"]),
        projection_tesim: json_to_index["projection"],
        provenanceControlled_ssim: json_to_index["source"] == "alma" ? Array(json_to_index["provenanceControlled"]).presence : nil,
        provenanceControlled_tesim: json_to_index["source"] == "alma" ? Array(json_to_index["provenanceControlled"]).presence : nil,
        provenanceUncontrolled_tesi: json_to_index["provenanceUncontrolled"],
        public_bsi: true, # TEMPORARY, makes everything public
        publisher_tesim: json_to_index["publisher"],
        publisher_ssim: json_to_index["publisher"],
        quicksearchId_ssi: generate_quicksearch_id(bib),
        recordType_ssi: json_to_index["recordType"],
        relatedResourceOnline_ssim: json_to_index["relatedResourceOnline"],
        reparativeDescription_tesim: json_to_index["reparativeDescription"],
        repository_ssi: self&.admin_set&.label,
        repository_ssim: self&.admin_set&.label,
        resourceType_ssim: json_to_index["itemType"],
        resourceType_tesim: json_to_index["itemType"],
        resourceVersionOnline_ssim: json_to_index["resourceVersionOnline"],
        rights_ssim: rights_statement,
        rights_tesim: rights_statement,
        scale_tesim: json_to_index["scale"],
        sensitive_materials_ssi: sensitive_materials.presence,
        series_ssi: json_to_index["series"],
        series_sort_ssi: series_sort(json_to_index),
        source_ssim: json_to_index["source"], # refers to source of metadata, e.g. Ladybird, Voyager, etc.
        sourceCreated_tesim: json_to_index["sourceCreated"],
        sourceDate_tesim: json_to_index["sourceDate"],
        sourceEdition_tesim: json_to_index["sourceEdition"], # Not currently in Blacklight application
        sourceNote_tesim: json_to_index["sourceNote"],
        sourceTitle_tesim: json_to_index["sourceTitle"],
        sourceCreator_tesim: json_to_index["sourceCreator"],
        subjectEra_ssim: json_to_index["subjectEra"],
        subjectGeographic_ssim: json_to_index["subjectGeographic"],
        subjectGeographic_tesim: json_to_index["subjectGeographic"],
        subjectHeading_ssim: json_to_index["subjectHeading"],
        subjectHeadingFacet_ssim: subject_headings_to_facet(json_to_index["subjectHeading"]),
        subjectTitle_tsim: json_to_index["subjectTitle"],
        subjectTitleDisplay_tsim: json_to_index["subjectTitleDisplay"],
        subjectName_ssim: json_to_index["subjectName"],
        subjectName_tesim: json_to_index["subjectName"],
        subjectTopic_tesim: json_to_index["subjectTopic"],
        subjectTopic_ssim: json_to_index["subjectTopic"],
        thumbnail_path_ss: representative_thumbnail_url,
        title_tesim: json_to_index["title"],
        title_ssim: json_to_index["title"],
        uri_ssim: json_to_index["uri"],
        url_suppl_ssim: json_to_index["relatedUrl"],
        viewing_hint_ssi: display_layout,
        visibility_ssi: visibility,
        type_ssi: 'parent'
      }.delete_if { |_k, v| v.blank? } # Delete nil, [], and empty string values
    end
  end
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  def to_solr_full_text(json_to_index = nil)
    solr_document = to_solr(json_to_index)
    child_solr_documents = child_object_solr_documents
    solr_document[:fulltext_tesim] = child_solr_documents.map { |child_solr_document| child_solr_document.try(:[], :child_fulltext_tesim) } unless solr_document.nil? || child_solr_documents.nil?

    [solr_document, child_solr_documents]
  end

  def child_object_solr_documents
    if full_text?
      full_text_array = child_objects.map do |child_object|
        child_object_full_text = S3Service.download_full_text(child_object.remote_ocr_path)

        child_object_to_solr_full_text(child_object, child_object_full_text) unless child_object_full_text.nil?
      end
      full_text_array.compact
    else
      child_object_array = child_objects.map do |child_object|
        child_object_to_solr(child_object)
      end
      child_object_array.compact
    end
  end

  def child_object_to_solr_full_text(child_object, child_object_full_text)
    parent_object = child_object.parent_object
    {
      id: child_object.oid,
      parent_ssi: parent_object.oid,
      child_fulltext_tesim: child_object_full_text,
      child_fulltext_wstsim: child_object_full_text,
      child_fulltext_updated_dtsi: child_object.last_fulltext_update&.utc&.iso8601,
      child_fulltext_note_ssi: child_object.fulltext_file_note.presence,
      caption_tesim: child_object.caption,
      caption_wstsim: child_object.caption,
      type_ssi: 'child'
    }
  end

  def child_object_to_solr(child_object)
    parent_object = child_object.parent_object
    {
      id: child_object.oid,
      parent_ssi: parent_object.oid,
      caption_tesim: child_object.caption,
      caption_wstsim: child_object.caption,
      type_ssi: 'child'
    }
  end

  # rubocop:disable Metrics/PerceivedComplexity
  def expand_date_structured(date_structured)
    return nil unless date_structured&.is_a?(Array)
    date_structured.each_with_object(Set.new) do |date, set|
      if date.include? '/'
        dates = date.split('/')
        if dates.count == 2
          date1 = dates[0].to_i
          date2 = dates[1].to_i
          date2 = Time.now.utc.year if date2 == 9999
          (date1..date2).each { |range_date| set << range_date }
        end
      else
        set << date.to_i
      end
    end.sort.to_a
  end
  # rubocop:enable Metrics/PerceivedComplexity

  def ancestor_structure(ancestor_title)
    # Building the hierarchy structure
    return nil unless ancestor_title&.is_a?(Array)
    anc_struct = []
    ancestor_title = ancestor_title.reverse
    arr_size = 0
    prev_string = ""
    ancestor_title.each do |anc|
      prev_string += (ancestor_title[arr_size - 1]).to_s + " > " unless arr_size.zero?
      anc = prev_string + anc + " > "
      anc.gsub!("&amp;", "&")
      formatted = anc[0...-3]
      anc_struct.push(formatted)
      arr_size += 1
    end
    anc_struct
  end

  def generate_hash
    Digest::MD5.hexdigest oid.to_s
  end

  def generate_pid(project_identifier)
    project_identifier.presence || self&.project_identifier || nil
  end

  def generate_digitization_note(digitization_note)
    digitization_note.presence || self&.digitization_note || nil
  end

  def generate_digitization_funding_source(digitization_funding_source)
    digitization_funding_source.presence || self&.digitization_funding_source || nil
  end

  def extent_of_digitization_text
    extent_of_digitization.presence || "Unspecified"
  end

  # not ASpace records will use the repository value
  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity
  def generate_ancestor_title(ancestor_title)
    ancestor_title = if ancestor_title&.is_a?(Array)
                       ancestor_title.map { |a| a.gsub("&amp;", "&") }
                     else
                       ancestor_title.present? ? ancestor_title.gsub("&amp;", "&") : ""
                     end
    ancestor_title.presence || [self&.admin_set&.label] || nil
  end
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  def generate_orbis_id(bib)
    (bib.to_i.positive? && bib.presence) || nil
  end

  def generate_quicksearch_id(bib)
    (bib.present? && bib.start_with?("b") && bib) || nil
  end

  def series_sort(json_to_index)
    return nil unless json_to_index['series'].present? && json_to_index['archivalSort']
    # only get the first portion of the sort, that represents the series sort value.
    sort = json_to_index['archivalSort'].split(".")[0]
    "#{sort}|#{json_to_index['series']}"
  end

  def subject_headings_to_facet(subject_headings)
    return nil unless subject_headings
    facets = []
    subject_headings.each do |subject_heading|
      components = subject_heading.split(" > ")
      components.each_index do |ix|
        facets << components[0..ix].join(" > ")
      end
    end
    facets
  end
end
