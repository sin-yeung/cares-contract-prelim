group "default" {
  targets = ["patcher-base"]
}

target "patcher-base" {
  dockerfile = "oss-crs/base.Dockerfile"
  context    = "."
  tags       = ["local/crs-contract-proto-base:0.1.0"]
}
