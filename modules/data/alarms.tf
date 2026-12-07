///////////////////////////////////////////////////////////[ ALARMS ]////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# CloudWatch alarms from the alarms map of each service, with the dimensions each namespace needs (R14: the old
# alarms used dimensions the metrics never carry, so they stayed in INSUFFICIENT_DATA). All go to the devops topic.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  database_alarm_targets = local.aurora ? {
    for role in local.aurora_instances : role => { DBInstanceIdentifier = "${local.database_identifier}-${role}" }
    } : {
    instance = { DBInstanceIdentifier = local.database_identifier }
  }

  # ElastiCache publishes per node: <replication group>-00N.
  cache_alarm_targets = merge([
    for name, cluster in local.cache_clusters : {
      for node in range(cluster.num_cache_clusters) :
      format("%s-%03d", name, node + 1) => { CacheClusterId = format("%s-%s-%03d", local.name_prefix, name, node + 1) }
    }
  ]...)

  search_alarm_targets = var.search.create ? {
    domain = { DomainName = local.search_domain, ClientId = local.account_id }
  } : {}

  alarms = merge(
    { for item in setproduct(keys(local.database_alarm_targets), keys(var.database.alarms)) :
      "database-${item[0]}-${item[1]}" => merge(var.database.alarms[item[1]], {
        namespace  = "AWS/RDS"
        dimensions = local.database_alarm_targets[item[0]]
      })
    },
    { for item in setproduct(keys(local.cache_alarm_targets), keys(var.cache.alarms)) :
      "cache-${item[0]}-${item[1]}" => merge(var.cache.alarms[item[1]], {
        namespace  = "AWS/ElastiCache"
        dimensions = local.cache_alarm_targets[item[0]]
      })
    },
    { for item in setproduct(keys(local.search_alarm_targets), keys(var.search.alarms)) :
      "search-${item[1]}" => merge(var.search.alarms[item[1]], {
        namespace  = "AWS/ES"
        dimensions = local.search_alarm_targets[item[0]]
      })
    },
  )
}

resource "aws_cloudwatch_metric_alarm" "data" {
  for_each            = local.alarms
  alarm_name          = "${local.name_prefix}-${each.key}"
  alarm_description   = "${local.name_prefix}: ${each.value.metric_name} ${each.value.comparison_operator} ${each.value.threshold}"
  namespace           = each.value.namespace
  metric_name         = each.value.metric_name
  dimensions          = each.value.dimensions
  comparison_operator = each.value.comparison_operator
  statistic           = each.value.statistic
  threshold           = each.value.threshold
  period              = each.value.period
  evaluation_periods  = each.value.evaluation_periods
  treat_missing_data  = "missing"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]

  depends_on = [aws_rds_cluster_instance.aurora, aws_db_instance.mysql, aws_elasticache_replication_group.cache, aws_opensearch_domain.search]
}
