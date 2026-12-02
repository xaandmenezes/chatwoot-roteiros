class Api::V1::Accounts::InternalChat::CategoriesController < Api::V1::Accounts::InternalChat::BaseController
  before_action :set_category, only: [:update, :destroy]

  def index
    authorize InternalChat::Category
    categories = Current.account.internal_chat_categories.ordered
    render json: { payload: categories.map { |category| category_json(category) } }
  end

  def create
    category = Current.account.internal_chat_categories.new(category_params)
    authorize category
    category.save!
    render json: category_json(category), status: :created
  end

  def update
    authorize @category
    @category.update!(category_params)
    render json: category_json(@category)
  end

  def destroy
    authorize @category
    @category.destroy!
    head :ok
  end

  private

  def set_category
    @category = Current.account.internal_chat_categories.find(params[:id])
  end

  def category_params
    params.permit(:name, :position)
  end
end
