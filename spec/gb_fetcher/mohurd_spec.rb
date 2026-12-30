# frozen_string_literal: true

require "json"

RSpec.describe GbFetcher::Mohurd do
  fixtures = File.expand_path("../fixtures", __dir__)
  let(:article_2026) { File.read(File.join(fixtures, "mohurd_article_2026.html"), encoding: "UTF-8") }
  let(:article_2018) { File.read(File.join(fixtures, "mohurd_article_2018_revision.html"), encoding: "UTF-8") }
  let(:article_2006) { File.read(File.join(fixtures, "mohurd_article_2006.html"), encoding: "UTF-8") }
  let(:column_page) { File.read(File.join(fixtures, "mohurd_bzgg_index.html"), encoding: "UTF-8") }
  let(:unit_page) { File.read(File.join(fixtures, "mohurd_unit_page1.json"), encoding: "UTF-8") }

  describe ".national?" do
    it "keeps national-standard notices and drops the other notices" do
      expect(described_class.national?("住房城乡建设部关于发布国家标准《房屋修缮工程工程量计算标准》的公告")).to be true
      expect(described_class.national?("住房城乡建设部关于发布国家标准《建筑设计防火规范》局部修订的公告")).to be true
      expect(described_class.national?("住房城乡建设部关于发布行业标准《住房公积金基础数据标准》的公告")).to be false
      expect(described_class.national?("住房城乡建设部关于发布《建筑设计防火规范》等7项工程建设标准英文版的公告")).to be false
      expect(described_class.national?("关于废止《制冷设备安装工程施工及验收规范》等三项国家标准的公告")).to be false
      expect(described_class.national?("住房城乡建设部办公厅关于举办宣贯培训班的通知")).to be false
    end
  end

  describe ".column_config" do
    it "reads the unit-build configuration from the column page" do
      allow(GbFetcher::Http).to receive(:get).with(described_class::COLUMN_URL).and_return(column_page)

      config = described_class.column_config

      expect(config["webId"]).to eq "86ca573ec4df405db627fdc2493677f3"
      expect(config["pageId"]).to eq "Y53uSscFTKvrbHxaF9Cvp"
      expect(config["tagId"]).to eq "栏目-list"
      expect(config["url"]).to eq "/api-gateway/jpaas-publish-server/front/page/build/unit"
    end
  end

  describe ".unit_url" do
    it "carries the page number in paramJson" do
      config = {
        "parseType" => "bulidstatic", "webId" => "W", "pageId" => "P",
        "pageType" => "column", "tagId" => "栏目-list", "tplSetId" => "T",
        "url" => "/api-gateway/jpaas-publish-server/front/page/build/unit",
      }
      url = described_class.unit_url(config, 3)

      expect(url).to start_with "https://www.mohurd.gov.cn/api-gateway/jpaas-publish-server/front/page/build/unit?"
      expect(url).to include "webId=W"
      expect(url).to include "paramJson=%7B%22pageNo%22%3A3%2C%22pageSize%22%3A20%7D"
    end
  end

  describe ".parse_unit_page" do
    it "reads the notices and the pagination from a unit page" do
      page = described_class.parse_unit_page(unit_page)

      expect(page[:count]).to eq 3261
      expect(page[:rows]).to eq 20
      expect(page[:items].size).to eq 20
      expect(page[:items].first[:url])
        .to eq "https://www.mohurd.gov.cn/gongkai/zc/wjk/art/2026/art_8c6a792b10f344fbadaa2f9385d7aaa1.html"
      expect(page[:items].first[:date]).to eq "2026-12-11"
      expect(page[:items][2][:title]).to include "内河通航标准"
    end
  end

  describe ".parse_article" do
    it "reads the metadata list of the 信息公开 article template" do
      announcement = described_class.parse_article(article_2026, "https://www.mohurd.gov.cn/a")

      expect(announcement.title).to eq "住房城乡建设部关于发布国家标准《房屋修缮工程工程量计算标准》的公告"
      expect(announcement.name).to eq "房屋修缮工程工程量计算标准"
      expect(announcement.code).to eq "GB/T 51479-2026"
      expect(announcement.published).to eq "2026-10-23"
      expect(announcement.implemented).to eq "2027-02-01"
      expect(announcement.issuer).to eq "住房城乡建设部"
      expect(announcement.doc_no).to eq "中华人民共和国住房和城乡建设部公告2026年第154号"
      expect(announcement.revision).to be false
    end

    it "reads a 局部修订 notice: title, doc number, signature date and the number" do
      announcement = described_class.parse_article(article_2018, "https://www.mohurd.gov.cn/b")

      expect(announcement.title).to include "局部修订"
      expect(announcement.name).to eq "建筑设计防火规范"
      expect(announcement.code).to eq "GB 50016-2014"
      expect(announcement.published).to eq "2018-03-30"
      expect(announcement.implemented).to eq "2018-10-01"
      expect(announcement.doc_no).to eq "中华人民共和国住房和城乡建设部公告2018第35号"
      expect(announcement.revision).to be true
    end

    it "reads the older 普通文章页 template" do
      announcement = described_class.parse_article(article_2006, "https://www.mohurd.gov.cn/c")

      expect(announcement.title).to eq "建设部关于发布国家标准《建筑设计防火规范》的公告"
      expect(announcement.name).to eq "建筑设计防火规范"
      expect(announcement.code).to eq "GB 50016-2006"
      expect(announcement.published).to eq "2006-07-21"
      expect(announcement.implemented).to eq "2006-12-01"
      expect(announcement.doc_no).to eq "中华人民共和国建设部公告第450号"
      expect(announcement.revision).to be false
    end
  end

  describe ".code_of" do
    it "normalizes the standard number from the notice body" do
      expect(described_class.code_of("现批准《建筑设计防火规范》为国家标准，编号为GB50016-2014，自2015年5月1日起实施。"))
        .to eq "GB 50016-2014"
      expect(described_class.code_of("现批准国家标准《建筑设计防火规范》GB50016-2014局部修订的条文，自2018年10月1日起实施。"))
        .to eq "GB 50016-2014"
      expect(described_class.code_of("现批准《绿色建筑评价标准》为国家标准，编号为GB/T50378-2019。"))
        .to eq "GB/T 50378-2019"
      expect(described_class.code_of("编号为GB 55016—2021")).to eq "GB 55016-2021"
    end

    it "ignores a number outside the engineering-construction 5xxxx series" do
      expect(described_class.code_of("现批准《某标准》为国家标准，编号为GB/T 1.1-2020。")).to be_nil
    end
  end

  describe ".each_announcement" do
    it "walks the listing pages, keeps national notices and parses their articles" do
      html = <<~HTML
        <div class="pagination" rows="20" count="21" pageNo="1"></div>
        <ul>
          <li class="date"><a class="fl" href="/gongkai/a.html" title="住房城乡建设部关于发布国家标准《房屋修缮工程工程量计算标准》的公告">房屋修缮</a><span class="date-info">2026-11-30</span></li>
          <li class="date"><a class="fl" href="/gongkai/b.html" title="住房城乡建设部关于发布行业标准《住房公积金基础数据标准》的公告">行业标准</a><span class="date-info">2026-09-04</span></li>
        </ul>
      HTML
      payload = JSON.generate({ "data" => { "html" => html } })
      config = { "parseType" => "bulidstatic", "webId" => "W", "pageId" => "P",
                 "pageType" => "column", "tagId" => "栏目-list", "tplSetId" => "T",
                 "url" => "/unit" }
      allow(described_class).to receive(:column_config).and_return(config)
      allow(described_class).to receive(:each_in_pool).and_call_original
      allow(GbFetcher::Http).to receive(:get) do |url|
        case url
        when described_class.unit_url(config, 1), described_class.unit_url(config, 2) then payload
        when "https://www.mohurd.gov.cn/gongkai/a.html" then article_2026
        else raise "unexpected #{url}"
        end
      end

      records = described_class.each_announcement(workers: 1).to_a

      expect(records.size).to eq 2 # both pages yield the same placeholder notice
      expect(records.first.code).to eq "GB/T 51479-2026"
      expect(records.first.published).to eq "2026-10-23"
    end
  end
end
