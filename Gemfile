# frozen_string_literal: true

source "https://rubygems.org"

# The GB flavor lives in the combined `relaton` gem (Relaton::Gb).
# Use git main while the flavor lands; switch to the released gem once a
# release carries it.
gem "relaton",
    git: "https://github.com/relaton/relaton.git",
    branch: "main"

# relaton-fetch is the producer side: the shared crawler.yml runs
# `bundle exec relaton-fetch <dataset>` while this Gemfile names the gem,
# instead of `bundle exec ruby crawler.rb`. Revert this line to roll back.
gem "relaton-fetch", git: "https://github.com/relaton/relaton-fetch.git", branch: "main"

# Pubid::Gb parses the index-v2 rows.
gem "pubid",
    git: "https://github.com/pubid/pubid.git",
    branch: "main"

# Pin psych: 5.3.0 breaks the YAML round-trip that check_data.rb depends on
# (key ordering / quoting). Same pin as relaton-data-niso.
gem "psych", "~> 5.2.6"

# check_data.rb prints a line diff on a round-trip mismatch.
gem "diff-lcs", "~> 1.5"

gem "rake", "~> 13.0"

group :test do
  gem "rspec", "~> 3.13"
end
