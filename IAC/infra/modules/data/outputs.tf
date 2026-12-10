output "rds_mysql_endpoint" {
  value = aws_db_instance.mysql.endpoint
}

output "rds_postgresql_endpoint" {
  value = aws_db_instance.postgresql.endpoint
}

output "dynamodb_carts_table" {
  value = aws_dynamodb_table.carts.name
}

output "elasticache_redis_endpoint" {
  value = "${aws_elasticache_cluster.redis.cache_nodes[0].address}:${aws_elasticache_cluster.redis.port}"
}

output "sqs_orders_queue_name" {
  value = aws_sqs_queue.orders.name
}

output "sqs_orders_queue_url" {
  value = aws_sqs_queue.orders.url
}
