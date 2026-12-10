output "vpc_id" {
  value = aws_vpc.this.id
}

output "public_subnet_id" {
  value = aws_subnet.public.id
}

output "public_subnet_b_id" {
  value = aws_subnet.public_b.id
}

output "public_subnet_ids" {
  value = [aws_subnet.public.id, aws_subnet.public_b.id]
}

output "all_subnet_ids" {
  value = [aws_subnet.public.id, aws_subnet.public_b.id, aws_subnet.private.id, aws_subnet.private_b.id]
}

output "private_subnet_id" {
  value = aws_subnet.private.id
}

output "private_subnet_b_id" {
  value = aws_subnet.private_b.id
}

output "private_subnet_ids" {
  value = [aws_subnet.private.id, aws_subnet.private_b.id]
}

output "private_subnet_cidr" {
  value = aws_subnet.private.cidr_block
}

output "private_route_table_id" {
  value = aws_route_table.private.id
}

output "nat_gateway_public_ip" {
  value = aws_eip.nat.public_ip
}

output "nat_gateway_b_public_ip" {
  value = aws_eip.nat_b.public_ip
}
