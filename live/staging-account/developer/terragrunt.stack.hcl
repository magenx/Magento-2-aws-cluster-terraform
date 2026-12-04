# The developer environment in the staging account. Settings: config.yaml next to this file.
#   terragrunt stack generate             writes the units to .terragrunt-stack/
#   terragrunt stack run -- plan          plans every unit in dependency order
# Units run in dependency order: foundation, network, registry, storage, data, edge, compute, release.

unit "foundation" {
  source = "../../../units/foundation"
  path   = "foundation"
}

unit "network" {
  source = "../../../units/network"
  path   = "network"
}

unit "registry" {
  source = "../../../units/registry"
  path   = "registry"
}

unit "storage" {
  source = "../../../units/storage"
  path   = "storage"
}

unit "data" {
  source = "../../../units/data"
  path   = "data"
}

unit "edge" {
  source = "../../../units/edge"
  path   = "edge"
}

unit "compute" {
  source = "../../../units/compute"
  path   = "compute"
}

unit "release" {
  source = "../../../units/release"
  path   = "release"
}
