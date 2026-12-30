# frozen_string_literal: true

require "relaton/gb"

RSpec.describe GbFetcher::Official do
  def announcement(**attrs)
    GbFetcher::Mohurd::Announcement.new(**{
      url: "https://www.mohurd.gov.cn/notice", title: "住房城乡建设部关于发布国家标准《某标准》的公告",
      name: "某标准", code: "GB 50016-2014", published: "2014-08-27", implemented: "2015-05-01",
      issuer: "住房城乡建设部", doc_no: "公告第517号", revision: false, list_date: "2014-08-28",
    }.merge(attrs))
  end

  def entry(**attrs)
    merged = {
      book_id: "1", url: nil,
      code: "GB50016-2014", title: "建筑设计防火规范", status: "现行",
      published: "2014-08-27", implemented: "2015-05-01", abolished: nil,
    }.merge(attrs)
    merged[:url] ||= "https://ebook.chinabuilding.com.cn/zbooklib/book/detail/show?SiteID=1&bookID=#{merged[:book_id]}"
    GbFetcher::Ebook::Entry.new(**merged)
  end

  describe ".parse_ebook_code" do
    it "splits the printed code into the base designation and the edition note" do
      parsed = described_class.parse_ebook_code(entry(code: "GB50016-2014(2018年版)", title: "建筑设计防火规范(2018年版)"))

      expect(parsed[:base]).to eq "GB 50016-2014"
      expect(parsed[:printed]).to eq "GB 50016-2014（2018年版）"
      expect(parsed[:title]).to eq "建筑设计防火规范"
      expect(parsed[:edition_year]).to eq "2018"
    end

    it "keeps a plain code as its own printed designation" do
      parsed = described_class.parse_ebook_code(entry(code: "GB/T50378-2019", title: "绿色建筑评价标准"))

      expect(parsed[:base]).to eq "GB/T 50378-2019"
      expect(parsed[:printed]).to eq "GB/T 50378-2019"
      expect(parsed[:edition_year]).to be_nil
    end

    it "expands a two-digit year and reads an edition note from the title" do
      parsed = described_class.parse_ebook_code(entry(code: "GB 50285-98", title: "道路工程制图标准"))
      titled = described_class.parse_ebook_code(entry(code: "GB50005-2003", title: "木结构设计规范(2005年版)"))

      expect(parsed[:base]).to eq "GB 50285-1998"
      expect(titled[:printed]).to eq "GB 50005-2003（2005年版）"
      expect(titled[:title]).to eq "木结构设计规范"
    end

    it "rejects codes outside the engineering-construction 5xxxx series" do
      expect(described_class.parse_ebook_code(entry(code: "GB/T 1.1-2020", title: "标准"))).to be_nil
    end
  end

  describe ".draft_entry?" do
    it "flags translations, drafts and commentary volumes" do
      expect(described_class.draft_entry?(entry(code: "GB50016-2014（2018）英文版", title: "建筑设计防火规范（英文版）"))).to be true
      expect(described_class.draft_entry?(entry(code: "GB50016-2014(2019年局部修订征求意见稿)", title: "建筑设计防火规范"))).to be true
      expect(described_class.draft_entry?(entry(code: "GB50017-2017-T", title: "钢结构设计标准(条文说明)"))).to be true
      expect(described_class.draft_entry?(entry(code: "GB51251-2017(公示版)", title: "建筑防烟排烟系统技术标准"))).to be true
      expect(described_class.draft_entry?(entry(code: "GB50016-2014(2018年版)", title: "建筑设计防火规范(2018年版)"))).to be false
    end
  end

  describe ".select_entries" do
    it "prefers the current edition, then the newest edition year" do
      old = entry(code: "GB50016-2014", status: "废止", abolished: "2018-10-01", published: "2014-08-27")
      current = entry(book_id: "2", code: "GB50016-2014(2018年版)", status: "现行", published: "2018-03-30")
      selected = described_class.select_entries([old, current])

      expect(selected["GB 50016-2014"].last).to be current
    end

    it "drops drafts and non-engineering entries" do
      draft = entry(code: "GB50016-2014(2019年局部修订征求意见稿)", title: "建筑设计防火规范(2019年局部修订征求意见稿)")
      other = entry(code: "GB/T 1.1-2020", title: "标准")

      expect(described_class.select_entries([draft, other])).to be_empty
    end
  end

  describe ".publisher_for" do
    it "maps the issuer and, without one, the ministry in office at the date" do
      expect(described_class.publisher_for("住房城乡建设部", "2020-01-01").first).to eq "中华人民共和国住房和城乡建设部"
      expect(described_class.publisher_for("中华人民共和国建设部", "2006-07-21").first).to eq "中华人民共和国建设部"
      expect(described_class.publisher_for(nil, "1991-11-15").first).to eq "中华人民共和国建设部"
      expect(described_class.publisher_for(nil, "2010-01-01").first).to eq "中华人民共和国住房和城乡建设部"
    end
  end

  describe ".reconcile" do
    it "joins an edition's e-book metadata with its official announcement" do
      revision = announcement(
        url: "https://www.mohurd.gov.cn/notice/2018", title: "住房城乡建设部关于发布国家标准《建筑设计防火规范》局部修订的公告",
        name: "建筑设计防火规范", published: "2018-03-30", implemented: "2018-10-01",
        doc_no: "公告2018第35号", revision: true,
      )
      original = announcement(implemented: "2015-05-01")
      entries = [
        entry(code: "GB50016-2014", status: "废止", abolished: "2018-10-01"),
        entry(book_id: "104559", code: "GB50016-2014(2018年版)", title: "建筑设计防火规范(2018年版)",
              status: "现行", published: "2018-03-30", implemented: "2018-10-01"),
      ]

      record = described_class.reconcile([original, revision], entries).find { |r| r.docid.to_s == "GB 50016-2014" }

      expect(record.printed).to eq "GB 50016-2014（2018年版）"
      expect(record.title).to eq "建筑设计防火规范"
      expect(record.published).to eq "2018-03-30"
      expect(record.implemented).to eq "2018-10-01"
      expect(record.status).to eq "activated"
      expect(record.source).to eq "https://www.mohurd.gov.cn/notice/2018"
      expect(record.publisher.first).to eq "中华人民共和国住房和城乡建设部"
    end

    it "builds a pre-2000 record from the e-book catalogue alone" do
      entries = [entry(book_id: "57769", code: "GB 50031-91", title: "乙炔站设计规范",
                       status: "废止", published: "1991-11-15", implemented: "1992-07-01", abolished: nil)]

      record = described_class.reconcile([], entries).first

      expect(record.docid.to_s).to eq "GB 50031-1991"
      expect(record.source).to include "bookID=57769"
      expect(record.publisher.first).to eq "中华人民共和国建设部"
      expect(record.status).to eq "obsoleted"
    end

    it "builds a brand-new standard the e-book library has not listed yet from its announcement" do
      only = announcement(code: "GB/T 51479-2026", name: "房屋修缮工程工程量计算标准",
                          published: "2026-10-23", implemented: "2027-02-01")

      record = described_class.reconcile([only], []).first

      expect(record.docid.to_s).to eq "GB/T 51479-2026"
      expect(record.title).to eq "房屋修缮工程工程量计算标准"
      expect(record.published).to eq "2026-10-23"
      expect(record.status).to be_nil
      expect(record.source).to eq "https://www.mohurd.gov.cn/notice"
    end

    it "keeps one record per base designation and drops the unreadable ones" do
      entries = [entry(code: "GB50016-2014(2018年版)", title: "建筑设计防火规范(2018年版)"),
                 entry(code: "GB/T 1.1-2020", title: "标准")]

      records = described_class.reconcile([], entries)

      expect(records.map { |r| r.docid.to_s }).to eq ["GB 50016-2014"]
    end
  end

  describe ".build_item" do
    let(:record) do
      described_class.reconcile(
        [announcement(implemented: "2018-10-01", published: "2018-03-30",
                      url: "https://www.mohurd.gov.cn/notice/2018", revision: true,
                      name: "建筑设计防火规范")],
        [entry(book_id: "104559", code: "GB50016-2014(2018年版)", title: "建筑设计防火规范(2018年版)",
               status: "现行", published: "2018-03-30", implemented: "2018-10-01")],
      ).first
    end

    it "round-trips through Relaton::Gb::Item's YAML" do
      item = described_class.build_item(record)

      expect(Relaton::Gb::Item.from_yaml(item.to_yaml).to_yaml).to eq item.to_yaml
    end

    it "carries the identifiers, dates, status, publisher, source and ext" do
      item = described_class.build_item(record)

      expect(item.docidentifier.map(&:content)).to eq ["GB 50016-2014", "GB 50016-2014（2018年版）"]
      expect(item.docidentifier.first.primary).to be true
      expect(item.title.first.content).to eq "建筑设计防火规范"
      expect(item.date.map { |d| [d.type, d.at.to_s] })
        .to eq [["published", "2018-03-30"], ["implemented", "2018-10-01"]]
      expect(item.status.stage.content).to eq "activated"
      expect(item.contributor.first.organization.name.first.content).to eq "中华人民共和国住房和城乡建设部"
      expect(item.source.first.content).to eq "https://www.mohurd.gov.cn/notice/2018"
      expect(item.ext.gbtype.scope).to eq "national"
      expect(item.ext.gbtype.mandate).to eq "mandatory"
      expect(item.ext.gbtype.topic).to eq "engineering-and-construction"
      expect(item.ext.plannumber).to eq "GB 50016"
      expect(item.ext.structuredidentifier.project_number.origyr).to eq "2014"
    end

    it "records an obsoleted edition with its abolishment date" do
      gone = described_class.reconcile(
        [announcement(published: "2019-03-13", implemented: "2019-08-01", name: "绿色建筑评价标准",
                      code: "GB/T 50378-2019")],
        [entry(code: "GB/T50378-2019", title: "绿色建筑评价标准", status: "废止",
               published: "2019-03-13", implemented: "2019-08-01", abolished: "2024-10-01")],
      ).first
      item = described_class.build_item(gone)

      expect(item.status.stage.content).to eq "obsoleted"
      expect(item.date.map(&:type)).to include "obsoleted"
      expect(item.date.find { |d| d.type == "obsoleted" }.at.to_s).to eq "2024-10-01"
      expect(item.ext.gbtype.mandate).to eq "recommended"
    end
  end
end
