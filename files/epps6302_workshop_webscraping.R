
# Block A

library(tidyverse)
library(rvest)
library(polite)
library(readr)
robotstxt::paths_allowed("https://books.toscrape.com/catalogue/")
session<-bow("https://books.toscrape.com/",user_agent ="EPPS6302 student; dal554787@utdallas.edu",delay =5)

parse_books <- function(pg) {
  pods <- html_elements(pg, "article.product_pod") # 20 books
  tibble(
    title = pods |> html_element("h3 a") |> html_attr("title"),
    price = pods |> html_element(".price_color") |> html_text2(),
    rating = pods |> html_element(".star-rating") |> html_attr("class"),
    stock = pods |> html_element(".availability") |> html_text2()
  )
}
pg1 <-nod(session, "catalogue/page-1.html") |> scrape()

books1 <- parse_books(pg1)
books1

stars <- c("One", "Two", "Three", "Four", "Five")
clean_books <- function(df) {
  df |> mutate(
    price = readr::parse_number(price), # "£51.77" -> 51.77
    rating = match(str_remove(rating, "star-rating "), stars),
    in_stock = str_detect(stock, "In stock")
  ) |> select(-stock)
}
books1 <- clean_books(books1)


get_page <- function(i) {
  nod(session, paste0("catalogue/page-", i, ".html")) |>
    scrape() |> parse_books() |> mutate(page = i)
}
books_raw <- map(1:5, get_page) |> list_rbind() # waits 5 s a page
dir.create("data", showWarnings = FALSE)
write_csv(books_raw, "data/books_raw.csv") 
books <- clean_books(books_raw)



# Block B

# count_quotes <- function(url) {
#   read_html(url) |> html_elements(".quote") |> length()
# }
# count_quotes("https://quotes.toscrape.com/")
# count_quotes("https://quotes.toscrape.com/js/")
# 
# 
# library(tidyverse)
# library(httr2)
# ua <- "EPPS6302 student; your-netid@utdallas.edu"
# 
# get_quotes <- function(page) {
#   Sys.sleep(1)
#   request("https://quotes.toscrape.com/api/quotes") |>
#     req_url_query(page = page) |>
#     req_user_agent(ua) |>
#     req_retry(max_tries = 3) |>
#     req_perform() |>
#     resp_body_json()
# }
# 
# j <- get_quotes(1)
# names(j) # has_next, page, quotes, tag, top_ten_tags
# 
# rectangle <- function(quote_list) {
#   tibble(q = quote_list) |>
#     unnest_wider(q) |>
#     hoist(author, author_name = "name", author_slug = "slug") |>
#     mutate(tags = map_chr(tags, \(x) paste(unlist(x), collapse = "; "))) |>
#     select(text, author_name, author_slug, tags)
# }
# 
# j<- rectangle(j$quotes)
# 
# 
# pages <- list(); p <- 1
# repeat {
#   pages[[p]] <- get_quotes(p)
#   if (!pages[[p]]$has_next) break
#   p <- p + 1
# }
# quotes <- map(pages, "quotes") |> list_flatten() |> rectangle()
# write_csv(quotes, "data/quotes.csv")
# 
# 
# live <- read_html_live("https://quotes.toscrape.com/js/")
# live |> html_elements(".quote .text") |> html_text2() # ten quotes
# live$view() # watch the browser
# 
